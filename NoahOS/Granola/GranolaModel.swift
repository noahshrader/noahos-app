import SwiftUI
import Observation
import os

/// Granola in the app: whether the account is connected, the sync that copies its meetings into the vault as notes, and
/// the schedule that runs it. The settings it shows are the vault's (`VaultState.granola`); the sign-in is this Mac's.
///
/// An automatic sync (on startup and every so often) leaves a meeting note that is already there alone, so what the person has
/// written in it stays; the Sync button refreshes every note. Meetings someone else recorded are never imported.
@MainActor @Observable final class GranolaModel {
    enum Connection: Equatable {
        case disconnected
        case connected
        /// The account was connected but Granola no longer accepts it.
        case needsReconnect(String)
    }

    /// How the last sync went, kept across launches.
    struct LastSync: Codable, Equatable {
        var date: Date
        var status: GranolaSyncStatus
        var message: String
    }

    /// Not private, nor is `sync(manual:)`: the debug scenario (`DebugGranola.swift`) drives them from another file.
    let store: VaultStore
    private let backend: GranolaBackend
    private let engine: GranolaSyncEngine
    private static let lastSyncKey = "granola.lastSync"

    private(set) var connection: Connection
    private(set) var isConnecting = false
    private(set) var isSyncing = false
    private(set) var lastSync: LastSync?
    /// Why connecting failed, until the next attempt.
    private(set) var connectError: String?

    private var scheduleTask: Task<Void, Never>?
    private var startupSyncDone = false

    init(store: VaultStore, backend: GranolaBackend) {
        self.store = store
        self.backend = backend
        let logger = Logger(subsystem: "com.noahshrader.NoahOSNotes", category: "granola")
        engine = GranolaSyncEngine(log: { logger.info("\($0, privacy: .private)") })   // meeting titles are in these: not shown outside this Mac's debugger
        switch backend.credentials {
        case nil: connection = .disconnected
        case let credentials? where credentials.isConnected: connection = .connected
        default: connection = .needsReconnect("Reconnect your Granola account.")
        }
        lastSync = UserDefaults.standard.data(forKey: Self.lastSyncKey).flatMap { try? JSONDecoder().decode(LastSync.self, from: $0) }
    }

    // MARK: Settings

    var settings: GranolaSettings { store.state.granola }
    var hasVault: Bool { store.vaultURL != nil }
    /// The connected account, as the person knows it.
    var accountLabel: String? { backend.credentials?.isConnected == true ? backend.credentials?.accountLabel : nil }
    var canSync: Bool { hasVault && settings.enabled && connection == .connected && !isSyncing }

    func setEnabled(_ enabled: Bool) { change { $0.enabled = enabled }; reschedule(syncNow: enabled) }
    func setInterval(_ interval: GranolaSyncInterval) { change { $0.interval = interval }; reschedule(syncNow: false) }
    func setTimeRange(_ range: GranolaTimeRange) { change { $0.timeRange = range } }
    func setMeetingsFolder(_ folder: String) { change { $0.meetingsFolder = folder } }

    private func change(_ edit: (inout GranolaSettings) -> Void) { store.updateState { edit(&$0.granola) } }

    /// The folders a meetings folder can be: every folder in the vault, and the one chosen even if it has no notes yet (a
    /// folder shows in the vault only once it holds a note, and the sync makes it when it writes the first).
    var folderChoices: [String] {
        func paths(_ nodes: [FolderNode]) -> [String] { nodes.flatMap { [$0.id] + paths($0.children ?? []) } }
        var all = paths(store.folderTree)
        let chosen = settings.folderPath
        if !all.contains(where: { $0.caseInsensitiveCompare(chosen) == .orderedSame }) { all.append(chosen) }
        return all.sorted { naturalOrder($0, $1) }
    }

    /// The folder to show as chosen: the vault's own spelling of it.
    var chosenFolder: String { folderChoices.first { $0.caseInsensitiveCompare(settings.folderPath) == .orderedSame } ?? settings.folderPath }

    // MARK: Connecting

    func connect() async {
        guard !isConnecting else { return }
        isConnecting = true
        connectError = nil
        defer { isConnecting = false }
        do {
            try await backend.connect()
            connection = .connected
            reschedule(syncNow: settings.enabled)
        } catch GranolaConnectError.cancelled {
            // the person closed Granola's page: nothing to report
        } catch {
            connectError = error.localizedDescription
        }
    }

    func disconnect() {
        scheduleTask?.cancel(); scheduleTask = nil
        backend.disconnect()
        connection = .disconnected
        connectError = nil
    }

    // MARK: Syncing

    /// The Sync button: every meeting in the range is refreshed, notes that are already there included.
    func syncNow() async { await sync(manual: true) }

    func sync(manual: Bool) async {
        guard !isSyncing, canSync, let root = store.vaultURL else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let tools = try await backend.tools()
            let credentials = backend.credentials
            let request = GranolaSyncRequest(
                root: root, settings: settings, manual: manual, identity: credentials?.identity ?? GranolaAccountIdentity(),
                identityConfirmed: credentials?.identityConfirmed ?? false, attendeeLinks: attendeeLinks())
            let outcome = try await engine.sync(request, using: tools)
            if outcome.identityMatched { backend.confirmIdentity() }
            await store.refreshIndex()
            let folded = outcome.insertedNotes.filter { !$0.foldedHeadingKeys.isEmpty }
            if !folded.isEmpty { store.updateState { state in for note in folded { state.setFoldedHeadings(Set(note.foldedHeadingKeys), in: note.path) } } }
            record(outcome.report.status, outcome.report.message)
        } catch is CancellationError {
            // the schedule was replaced or the account disconnected: nothing to report
        } catch let error as GranolaReconnectNeeded {
            guard backend.credentials != nil else { return }   // disconnected meanwhile
            connection = .needsReconnect(error.reason)
            scheduleTask?.cancel(); scheduleTask = nil
            record(.error, error.reason)
        } catch {
            record(.error, error.localizedDescription)
        }
    }

    private func record(_ status: GranolaSyncStatus, _ message: String) {
        let entry = LastSync(date: Date(), status: status, message: message)
        lastSync = entry
        if let data = try? JSONEncoder().encode(entry) { UserDefaults.standard.set(data, forKey: Self.lastSyncKey) }
    }

    /// Notes by the email address they list for a person, so an attendee is linked to the note about them.
    private func attendeeLinks() -> [String: String] {
        let index = store.index
        return GranolaAttendees.index(of: index.notes.compactMap { note in index.texts[note.id].map { (note.title, $0) } })
    }

    // MARK: Schedule

    /// Called when the app starts and when another vault is opened.
    func vaultOpened() {
        startupSyncDone = false
        reschedule(syncNow: false, startup: true)
    }

    /// Starts the timer again from the settings as they are now, with a sync first when asked (or, at startup, when the
    /// interval says to sync on startup).
    private func reschedule(syncNow: Bool, startup: Bool = false) {
        scheduleTask?.cancel(); scheduleTask = nil
        guard hasVault, settings.enabled, connection == .connected else { return }
        let first = syncNow || (startup && !startupSyncDone && settings.interval.syncsOnStartup)
        if startup { startupSyncDone = true }
        scheduleTask = Task { [weak self] in
            if first { await self?.sync(manual: false) }
            while !Task.isCancelled {
                guard let seconds = self?.settings.interval.seconds else { return }
                try? await Task.sleep(for: .seconds(seconds))
                if Task.isCancelled { return }
                await self?.sync(manual: false)
            }
        }
    }

    static func makeDefault(store: VaultStore) -> GranolaModel {
        #if DEBUG
        if CommandLine.arguments.contains("-devGranola") { return makeScenarioModel(store: store) }
        #endif
        return GranolaModel(store: store, backend: GranolaService())
    }
}
