import Foundation
import AppKit
import Observation

/// The cloud copy of the vault, from this Mac: whether it is on (this Mac's choice, off until the person turns it on), where the server is, and when it is brought up
/// to date. What is copied (all folders, or chosen ones) is the vault's (`MCPSettings.cloudAll`, `cloudFolders`). The copy is made only by `CloudSyncEngine`, which
/// never writes to the vault. Nothing is sent until the person has turned it on, after seeing what would be copied.
@MainActor @Observable final class CloudModel {
    private static let enabledKey = "cloud.enabled", serverKey = "cloud.server"

    let store: VaultStore
    private let tokens: any CloudTokenStore
    private let defaults: UserDefaults
    private let makeTransport: (URL, String) -> any CloudTransport
    @ObservationIgnored private var engine: CloudSyncEngine?
    @ObservationIgnored private var engineKey = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false
    @ObservationIgnored private var confirmAgain = false
    @ObservationIgnored private var emptyAgain = false

    private(set) var isEnabled: Bool
    private(set) var hasToken: Bool
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var report: CloudSyncEngine.Report?
    private(set) var problem: String?
    /// The cloud held back the removal of many notes: how many, for the person to confirm.
    private(set) var confirmation: CloudSyncEngine.Confirmation?
    var serverAddress: String { didSet { defaults.set(serverAddress, forKey: Self.serverKey) } }

    /// The defaults are the app's own; a debug check passes its own so that it touches neither the person's settings nor their Keychain, and a fake cloud.
    init(store: VaultStore, defaults: UserDefaults = .standard, tokens: any CloudTokenStore = KeychainCloudTokenStore(),
         makeTransport: @escaping (URL, String) -> any CloudTransport = { URLSessionCloudTransport(server: $0, token: $1) }) {
        self.store = store
        self.defaults = defaults
        self.tokens = tokens
        self.makeTransport = makeTransport
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        serverAddress = defaults.string(forKey: Self.serverKey) ?? ""
        hasToken = tokens.load() != nil
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon(after: .seconds(3)) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon(after: .seconds(10)) }   // the network takes a moment after a wake
        }
        store.indexChanged = { [weak self] in self?.syncSoon(after: .seconds(10)) }
    }

    // MARK: What is copied

    var settings: MCPSettings { store.state.mcp }
    var hasVault: Bool { store.vaultURL != nil }
    var isConfigured: Bool { URLSessionCloudTransport.serverURL(serverAddress) != nil && hasToken }

    func setCopiesAll(_ all: Bool) { store.updateState { $0.mcp.cloudAll = all }; syncSoon(after: .seconds(1)) }
    func setFolders(_ folders: [String]) { store.updateState { $0.mcp.cloudFolders = folders }; syncSoon(after: .seconds(1)) }

    /// What turning the copy on would copy now, for the person to read first.
    func preview() -> CloudScope.Preview { CloudScope(settings).preview(of: store.index) }

    // MARK: Turning it on and off

    func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do { try tokens.save(trimmed); hasToken = true; problem = nil; engine = nil; syncSoon(after: .seconds(1)) }
        catch { problem = error.localizedDescription }
    }

    func forgetToken() { tokens.remove(); hasToken = false; engine = nil }

    /// The person saw what would be copied and agreed.
    func turnOn() {
        isEnabled = true
        defaults.set(true, forKey: Self.enabledKey)
        syncSoon(after: .zero)
    }

    /// Stops copying. With `deletingCopy`, also empties the cloud copy (nothing is in scope any more), which takes the next run; the vault is never touched.
    func turnOff(deletingCopy: Bool) {
        isEnabled = false
        defaults.set(false, forKey: Self.enabledKey)
        debounce?.cancel()
        confirmation = nil
        if deletingCopy { run(emptying: true) }
    }

    // MARK: Running

    func vaultOpened() { syncSoon(after: .seconds(3)) }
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

    private func run(confirmingRemovals: Bool = false, emptying: Bool = false) {
        guard emptying || isEnabled else { return }
        guard isSyncing == false else {      // asked again while a run is under way: done once it ends, deletion and confirmation included
            if emptying { emptyAgain = true } else { runAgain = true; confirmAgain = confirmAgain || confirmingRemovals }
            return
        }
        guard let root = store.vaultURL else { return }
        guard let server = URLSessionCloudTransport.serverURL(serverAddress), let token = tokens.load() else {
            problem = "Set the server address and the device token to copy notes to the cloud."
            return
        }
        let key = server.absoluteString + "#" + String(token.hashValue)
        if engine == nil || engineKey != key { engine = CloudSyncEngine(transport: makeTransport(server, token)); engineKey = key }
        guard let engine else { return }
        var settings = store.state.mcp
        if emptying { settings.cloudAll = false; settings.cloudFolders = [] }
        let input = CloudSyncEngine.Input(root: root, index: store.index, settings: settings, scanComplete: !store.isIndexing, confirmRemovals: confirmingRemovals)
        isSyncing = true
        task = Task {
            defer {
                isSyncing = false
                if emptyAgain { emptyAgain = false; runAgain = false; confirmAgain = false; run(emptying: true) }
                else if runAgain {
                    let confirm = confirmAgain
                    runAgain = false; confirmAgain = false
                    if confirm { run(confirmingRemovals: true) } else { syncSoon(after: .seconds(2)) }
                }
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
