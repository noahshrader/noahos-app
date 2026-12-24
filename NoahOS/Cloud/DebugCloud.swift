#if DEBUG
import Foundation

/// Debug builds only. A cloud that answers as a script says, one note short of nothing, so that `-devCloud` can hold a copy under way and see what the model does then.
nonisolated final class DebugCloudServer: CloudTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _log: [String] = []
    private var _holding = false, _failing = false, _stale = false
    var log: [String] { lock.withLock { _log } }
    /// A manifest request waits for this to go false: a copy under way.
    var holding: Bool { get { lock.withLock { _holding } } set { lock.withLock { _holding = newValue } } }
    var failing: Bool { get { lock.withLock { _failing } } set { lock.withLock { _failing = newValue } } }
    /// The manifest says one note is gone, and the removal of it is held back until it is confirmed.
    var stale: Bool { get { lock.withLock { _stale } } set { lock.withLock { _stale = newValue } } }

    func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
        let json = JSONValue.parse(body)
        switch operation {
        case "settings":
            let all = json?["settings"]?["cloudAll"]?.bool ?? true
            let folders = json?["settings"]?["cloudFolders"]?.array?.count ?? 0
            lock.withLock { _log.append("settings:" + (all || folders > 0 ? "copying" : "nothing")) }
            return (200, Data(#"{"ok":true,"purged":0}"#.utf8))
        case "manifest":
            lock.withLock { _log.append("manifest") }
            while holding { try await Task.sleep(for: .milliseconds(20)) }
            if failing { throw CloudError(message: "The cloud did not answer.") }
            return (200, Data(#"{"need":[],"needLinks":[],"stale":\#(stale ? #"["Gone.md"]"# : "[]"),"unchanged":0,"outOfScope":0}"#.utf8))
        case "remove":
            let confirm = json?["confirm"]?.bool ?? false
            lock.withLock { _log.append("remove:confirm=\(confirm)") }
            if confirm { return (200, Data(#"{"ok":true,"needsConfirmation":false,"count":0,"total":0,"removed":30}"#.utf8)) }
            return (409, Data(#"{"ok":false,"needsConfirmation":true,"count":30,"total":40,"removed":0}"#.utf8))
        default:
            return (200, Data(#"{"stored":0,"rejected":[]}"#.utf8))
        }
    }
}

nonisolated final class DebugCloudTokens: CloudTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    func load() -> String? { lock.withLock { token } }
    func save(_ token: String) throws { lock.withLock { self.token = token } }
    func remove() { lock.withLock { token = nil } }
}

extension CloudModel {
    /// A model that touches neither the person's settings nor their Keychain, and a fake cloud.
    static func makeDebug(store: VaultStore, server: DebugCloudServer) -> CloudModel {
        let defaults = UserDefaults(suiteName: "com.noahshrader.NoahOSNotes.devCloud")!
        defaults.removePersistentDomain(forName: "com.noahshrader.NoahOSNotes.devCloud")
        return CloudModel(store: store, defaults: defaults, tokens: DebugCloudTokens(), makeTransport: { _, _ in server })
    }
}

extension VaultStore {
    /// Debug builds only. `-devCloud` (with `-devVault` on a disposable vault of a few notes, inside the app's container) drives the real `CloudModel`, the one Settings shows, against a
    /// fake cloud that can be held, made to fail, or made to ask for a confirmation: what Settings' buttons do while a copy is under way, and that the model never stays "syncing".
    func runCloudScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notes.count >= 2 && !isIndexing }) else { s.check("the vault was read", false); s.finish() }
            try? await Task.sleep(for: .seconds(4))      // a vault opened for the first time is given a note or two, and its index is not to change under the check
            let server = DebugCloudServer()
            let model = CloudModel.makeDebug(store: self, server: server)
            @MainActor func settled() async -> Bool { await s.wait(10) { !model.isSyncing } }
            func count(_ entry: String) -> Int { server.log.filter { $0 == entry }.count }

            s.check("it starts off, as the app does", !model.isEnabled && !model.isSyncing)
            model.serverAddress = "http://127.0.0.1:9"
            model.saveToken("debug-token")
            s.check("it is set up once it has an address and a token", model.isConfigured)

            // 1. A plain copy.
            model.turnOn()
            s.check("turning it on copies the notes", await s.wait(10) { model.report != nil } && model.lastSync != nil)
            s.check("…and the model is not left syncing", await settled())
            s.check("…having told the cloud what it holds", server.log.starts(with: ["settings:copying", "manifest"]) && model.report?.inScope == index.notes.count)

            // 2. Turn off and delete the copy while a copy is under way: the deletion is not lost.
            server.holding = true
            model.syncNow()
            s.check("a copy is under way", await s.wait(5) { model.isSyncing })
            let reportBefore = model.report
            model.turnOff(deletingCopy: true)
            s.check("turning it off with the copy deleted, during a copy, is accepted", !model.isEnabled)
            server.holding = false
            s.check("…the copy under way ends and the model is not left syncing", await settled())
            s.check("…and the deletion was made after it (the cloud was told nothing is to be copied)", await s.wait(10) { server.log.contains("settings:nothing") } && count("settings:nothing") == 1)
            s.check("…and it ends syncing too", await settled())
            s.check("…without an emptying run taking the place of the last report", model.report == reportBefore)

            // 3. Turn off and delete with nothing else going on.
            model.turnOn(); _ = await s.wait(10) { count("settings:copying") >= 3 }; _ = await settled()
            model.turnOff(deletingCopy: true)
            s.check("deleting the copy when nothing else is under way is done", await s.wait(10) { count("settings:nothing") == 2 })
            s.check("…and ends not syncing", await settled())

            // 4. A removal of many notes is held back until confirmed; confirming during a copy under way is not lost.
            server.stale = true
            model.turnOn()
            s.check("a removal of many notes is held back and the person is asked", await s.wait(10) { model.confirmation == CloudSyncEngine.Confirmation(count: 30, total: 40) })
            _ = await settled()
            server.holding = true
            model.syncNow()
            s.check("a copy is under way again", await s.wait(5) { model.isSyncing })
            model.syncNow(confirmingRemovals: true)      // the button "Remove Them from the Copy" while it is
            server.holding = false
            s.check("the confirmation given during it is carried out after it", await s.wait(10) { count("remove:confirm=true") == 1 })
            s.check("…and the model is not left syncing, nor asking again", await settled() && model.confirmation == nil)

            // 5. A cloud that does not answer: the model says so, is not left syncing, and works again afterwards.
            server.stale = false
            server.failing = true
            model.syncNow()
            s.check("a failure is said", await s.wait(10) { model.problem != nil })
            s.check("…and the model is not left syncing", await settled())
            server.failing = false
            model.syncNow()
            s.check("…and the next copy works and clears it", await s.wait(10) { model.problem == nil && !model.isSyncing } && model.problem == nil)

            // 6. Turning it off for good stops everything.
            model.turnOff(deletingCopy: false)
            let calls = server.log.count
            model.settingsChanged(); model.vaultOpened()
            try? await Task.sleep(for: .seconds(6))
            s.check("with it off, a settings change or a vault opening sends nothing", server.log.count == calls)
            s.finish()
        }
    }
}
#endif
