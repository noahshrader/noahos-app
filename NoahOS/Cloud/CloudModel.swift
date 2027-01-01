import Foundation
import AppKit
import Observation

/// The cloud copy of the workspace, from this Mac: whether it is on (this Mac's choice, off until the person turns it on), where the server is, and when it is brought up
/// to date. What is copied (all folders, or chosen ones) is the workspace's (`MCPSettings.cloudAll`, `cloudFolders`). The copy is made only by `CloudSyncEngine`, which
/// never writes to the workspace. Nothing is sent until the person has turned it on, after seeing what would be copied.
@MainActor @Observable final class CloudModel {
    let store: WorkspaceStore
    private let pairings: any CloudPairingStore
    private let makeTransport: (URL, String) -> any CloudTransport
    @ObservationIgnored private var engine: CloudSyncEngine?
    @ObservationIgnored private var applier: CloudContributionApplier?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var engineKey = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var confirmAgain = false
    @ObservationIgnored private var emptyAgain = false
    @ObservationIgnored private var contributionsAgain = false

    /// The server, the token and the switch, shared with the phone through iCloud Keychain: saved whenever they change.
    private var pairing: CloudPairing {
        didSet {
            guard pairing != oldValue else { return }
            do { try pairings.save(pairing) } catch { problem = error.localizedDescription }
        }
    }
    var isEnabled: Bool { pairing.isOn }
    var hasToken: Bool { pairing.token != nil }
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var report: CloudSyncEngine.Report?
    private(set) var problem: String?
    /// The cloud held back the removal of many notes: how many, for the person to confirm.
    private(set) var confirmation: CloudSyncEngine.Confirmation?
    /// What AI tools added in the cloud: those waiting for this Mac and those that ended without being applied, with the reason.
    private(set) var contributions = CloudContributionList(items: [], counts: [:])
    private(set) var lastApplied: Date?
    private(set) var applied: CloudContributionApplier.Report?
    private(set) var contributionProblem: String?
    var serverAddress: String {
        get { pairing.server }
        set { pairing.server = newValue }
    }

    /// The pairing is the Keychain's; a debug check passes its own so that it touches neither the person's Keychain nor their cloud, and a fake cloud.
    init(store: WorkspaceStore, pairings: any CloudPairingStore = KeychainCloudPairingStore(),
         makeTransport: @escaping (URL, String) -> any CloudTransport = { URLSessionCloudTransport(server: $0, token: $1) }) {
        self.store = store
        self.pairings = pairings
        self.makeTransport = makeTransport
        pairing = pairings.load() ?? CloudPairing()
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon(after: .seconds(3)) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon(after: .seconds(10)) }   // the network takes a moment after a wake
        }
        store.indexChanged = { [weak self] in self?.syncSoon(after: .seconds(10)) }
        // While the app is in use, contributions made in the cloud are picked up every five minutes (a light call: the notes themselves are not compared).
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard let self else { return }
                if self.isEnabled, NSApp.isActive { self.run(contributionsOnly: true) }
            }
        }
    }

    /// The client of Career Discovery's endpoints, which take the same server and device token as the copy (the feature needs the connection, not the copy turned on); nil while there is none.
    func careerSync() -> CareerSync? { pairing.connection.map { CareerSync(transport: makeTransport($0.server, $0.token)) } }

    /// Whether the copy leaves out the inbox, so that AI tools cannot add notes while it does (a note added must be one the copy can hold).
    var inboxIsLeftOut: Bool {
        guard isEnabled, !settings.cloudAll else { return false }
        return !CloudScope(settings).includes(MCPPolicy(settings).inbox + "/Note.md")
    }
    func includeInbox() { setFolders(settings.cloudFolders + [MCPPolicy(settings).inbox]) }

    /// The person's choice for a contribution that was not applied: try again, put a new note in the inbox, or let it go.
    func resolve(_ item: CloudContributionItem, _ choice: CloudContributionApplier.Choice) {
        guard let (_, applier) = clients() else { return }
        Task {
            do { try await applier.resolve(item.id, choice); contributionProblem = nil }
            catch { contributionProblem = error.localizedDescription; return }
            run(contributionsOnly: true)
        }
    }

    // MARK: What is copied

    var settings: MCPSettings { store.state.mcp }
    var hasWorkspace: Bool { store.workspaceURL != nil }
    var isConfigured: Bool { URLSessionCloudTransport.serverURL(serverAddress) != nil && hasToken }

    func setCopiesAll(_ all: Bool) { store.updateState { $0.mcp.cloudAll = all }; syncSoon(after: .seconds(1)) }
    func setFolders(_ folders: [String]) { store.updateState { $0.mcp.cloudFolders = folders }; syncSoon(after: .seconds(1)) }

    /// What turning the copy on would copy now, for the person to read first.
    func preview() -> CloudScope.Preview { CloudScope(settings).preview(of: store.index) }

    // MARK: Turning it on and off

    func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        problem = nil
        pairing.token = trimmed
        engine = nil
        syncSoon(after: .seconds(1))
    }

    func forgetToken() { pairing.token = nil; engine = nil }

    /// The person saw what would be copied and agreed.
    func turnOn() {
        pairing.isOn = true
        syncSoon(after: .zero)
    }

    /// Stops copying. With `deletingCopy`, also empties the cloud copy (nothing is in scope any more), which takes the next run; the workspace is never touched.
    func turnOff(deletingCopy: Bool) {
        pairing.isOn = false
        debounce?.cancel()
        confirmation = nil
        if deletingCopy { run(emptying: true) }
    }

    // MARK: Running

    func workspaceOpened() { syncSoon(after: .seconds(3)) }
    func settingsChanged() { syncSoon(after: .seconds(5)) }

    func syncNow(confirmingRemovals: Bool = false) {
        debounce?.cancel()
        run(confirmingRemovals: confirmingRemovals)
    }

    private func syncSoon(after delay: Duration) {
        guard isEnabled else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    /// The two ends of the cloud's endpoints, made again when the address or the token changes.
    private func clients() -> (CloudSyncEngine, CloudContributionApplier)? {
        guard let (server, token) = pairing.connection else {
            problem = "Set the server address and the device token to copy notes to the cloud."
            return nil
        }
        let key = server.absoluteString + "#" + String(token.hashValue)
        if engine == nil || applier == nil || engineKey != key {
            let transport = makeTransport(server, token)
            engine = CloudSyncEngine(transport: transport); applier = CloudContributionApplier(transport: transport); engineKey = key
        }
        guard let engine, let applier else { return nil }
        return (engine, applier)
    }

    /// One run: what AI tools added in the cloud is applied to the workspace first, then (unless `contributionsOnly`) the copy is brought up to date.
    private func run(confirmingRemovals: Bool = false, emptying: Bool = false, contributionsOnly: Bool = false) {
        guard emptying || isEnabled else { return }
        guard isSyncing == false else {      // asked again while a run is under way: done once it ends, deletion and confirmation included
            if emptying { emptyAgain = true }
            else if contributionsOnly { contributionsAgain = true }
            else { runAgain = true; confirmAgain = confirmAgain || confirmingRemovals }
            return
        }
        guard let root = store.workspaceURL, let (engine, applier) = clients() else { return }
        var settings = store.state.mcp
        if emptying { settings.cloudAll = false; settings.cloudFolders = [] }
        var input = CloudSyncEngine.Input(root: root, index: store.index, settings: settings, scanComplete: !store.isIndexing, confirmRemovals: confirmingRemovals)
        isSyncing = true
        task = Task {
            defer {
                isSyncing = false
                if contributionsAgain, !emptyAgain, !runAgain { contributionsAgain = false; run(contributionsOnly: true) }
                if emptyAgain { emptyAgain = false; runAgain = false; confirmAgain = false; run(emptying: true) }
                else if runAgain {
                    let confirm = confirmAgain
                    runAgain = false; confirmAgain = false
                    if confirm { run(confirmingRemovals: true) } else { syncSoon(after: .seconds(2)) }
                }
            }
            if !emptying {
                // What AI tools added while this Mac was off, before the copy is compared with the workspace.
                var wrote = false
                do {
                    let done = try await applier.run(.init(root: root, settings: store.state.mcp))
                    if done.total > 0 { applied = done; lastApplied = Date() }
                    wrote = done.applied > 0
                    contributions = try await applier.list()
                    contributionProblem = nil
                } catch is CancellationError {
                } catch { contributionProblem = error.localizedDescription; wrote = await applier.wroteInLastRun > 0 }      // a run cut short may have written some
                if wrote {
                    // The workspace is read again before the copy is compared with it: compared with the index from before, a note just made would be missing from it, and the
                    // cloud would take it out of the copy until the next run.
                    await store.refreshIndex()
                    input.index = store.index
                    input.scanComplete = !store.isIndexing
                }
                if contributionsOnly { return }
            }
            do {
                let result = try await engine.sync(input)
                if emptying { return }      // the copy was emptied: what it reports is not the copy's state
                report = result
                lastSync = Date()
                problem = nil
                confirmation = result.confirmation
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
