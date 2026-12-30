import UIKit

/// The cloud copy kept up to date from the phone too, so that what is written here reaches AI tools with the Mac asleep or closed: the same synchronization as the Mac's
/// (`CloudSyncEngine`), sending only notes (`Input.notesOnly`). The Mac pairs and the phone uses its pairing, which iCloud Keychain brings here (`CloudPairing`); nothing is
/// sent while there is none, while the copy is off, or while it copies nothing. What AI tools add in the cloud is applied by the Mac alone, so that it is never applied twice.
///
/// A run follows a change to the index (a note saved here, or what iCloud brought), after a pause; the app coming forward; and the app leaving the front, which asks the
/// system for the time to finish. One that fails is tried again a minute later.
@MainActor final class PhoneCloud {
    private let workspace: PhoneWorkspace
    private let pairings: any CloudPairingStore
    private var engine: CloudSyncEngine?
    private var engineKey = ""
    private var isSyncing = false
    private var runAgain = false
    private var pending: Task<Void, Never>?

    /// The pause after a change before the copy is brought up to date, and the wait before a run that failed is tried again.
    private static let pause: Duration = .seconds(5), retry: Duration = .seconds(60)

    init(workspace: PhoneWorkspace, pairings: any CloudPairingStore = KeychainCloudPairingStore()) {
        self.workspace = workspace
        self.pairings = pairings
        workspace.indexChanged = { [weak self] in self?.syncSoon() }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon() }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSoon() }
        }
    }

    /// A run after the pause; at once, with the time asked of the system, while the app is not in front (what was just saved on leaving it is sent before it is suspended).
    private func syncSoon(after delay: Duration = pause) {
        pending?.cancel()
        if UIApplication.shared.applicationState == .background {
            BackgroundWork.keepRunning("Cloud copy") { [weak self] in await self?.run() }
            return
        }
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.run()
        }
    }

    private func run() async {
        guard !isSyncing else { runAgain = true; return }      // asked again while a run is under way: once more when it ends
        guard let root = workspace.workspaceURL, let pairing = pairings.load(), pairing.isOn, let (server, token) = pairing.connection else { return }
        let settings = workspace.state.mcp
        guard settings.cloudAll || !settings.cloudFolders.isEmpty else { return }
        let key = server.absoluteString + "#" + String(token.hashValue)
        if engine == nil || engineKey != key { engine = CloudSyncEngine(transport: URLSessionCloudTransport(server: server, token: token)); engineKey = key }
        guard let engine else { return }
        isSyncing = true
        defer {
            isSyncing = false
            if runAgain { runAgain = false; syncSoon() }
        }
        do {
            _ = try await engine.sync(.init(root: root, index: workspace.index, settings: settings, scanComplete: !workspace.isIndexing, notesOnly: true))
        } catch is CancellationError {
        } catch {
            if !runAgain { syncSoon(after: Self.retry) }
        }
    }
}
