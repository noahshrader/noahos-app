#if DEBUG
import Foundation

/// Debug builds only. A cloud that answers as a script says, one note short of nothing, so that `-devCloud` can hold a copy under way and see what the model does then.
nonisolated final class DebugCloudServer: CloudTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _log: [String] = []
    private var _holding = false, _failing = false, _stale = false, _failingPending = false
    private var _offered: [String] = []      // operations (as the cloud's JSON) offered until they are acknowledged
    private var _listing = #"{"items":[],"counts":{}}"#
    private var _manifests: [[String]] = []
    var log: [String] { lock.withLock { _log } }
    /// The paths each manifest listed, in order.
    var manifests: [[String]] { lock.withLock { _manifests } }
    /// A manifest request waits for this to go false: a copy under way.
    var holding: Bool { get { lock.withLock { _holding } } set { lock.withLock { _holding = newValue } } }
    var failing: Bool { get { lock.withLock { _failing } } set { lock.withLock { _failing = newValue } } }
    /// The manifest says one note is gone, and the removal of it is held back until it is confirmed.
    var stale: Bool { get { lock.withLock { _stale } } set { lock.withLock { _stale = newValue } } }

    /// The next `pending` request fails (the cloud does not answer) while this is true.
    var failingPending: Bool { get { lock.withLock { _failingPending } } set { lock.withLock { _failingPending = newValue } } }
    /// An operation to offer, as a person's contribution made in the cloud: a new note.
    func offerNote(id: String, title: String, folder: String, text: String) {
        let op = #"{"id":"\#(id)","tool":"create_note","kind":"create","source":"Claude","connection":"ChatGPT","path":"\#(folder)/\#(title).md","title":"\#(title)","folder":"\#(folder)","text":\#(String(data: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), encoding: .utf8) ?? "\"\""),"bodySha":"x","createdAt":"\#(ISO8601DateFormatter().string(from: Date().addingTimeInterval(-30)))","attempts":0}"#
        lock.withLock { _offered.append(op) }
    }
    /// What Settings lists (the cloud's `contributions` answer).
    func listing(_ json: String) { lock.withLock { _listing = json } }

    func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
        let json = JSONValue.parse(body)
        switch operation {
        case "pending":
            lock.withLock { _log.append("pending") }
            if failingPending { throw CloudError(message: "The cloud did not answer.") }
            return (200, Data(#"{"ops":[\#(lock.withLock { _offered }.joined(separator: ","))]}"#.utf8))
        case "ack":
            let id = json?["id"]?.string ?? "", state = json?["state"]?.string ?? ""
            lock.withLock { _log.append("ack:\(state)"); if state != "retry" { _offered.removeAll { $0.contains("\"id\":\"\(id)\"") } } }
            return (200, Data(#"{"ok":true}"#.utf8))
        case "contributions": return (200, Data(lock.withLock { _listing }.utf8))
        case "resolve":
            lock.withLock { _log.append("resolve:\(json?["action"]?.string ?? "")") }
            return (200, Data(#"{"ok":true}"#.utf8))
        case "settings":
            let all = json?["settings"]?["cloudAll"]?.bool ?? true
            let folders = json?["settings"]?["cloudFolders"]?.array?.count ?? 0
            lock.withLock { _log.append("settings:" + (all || folders > 0 ? "copying" : "nothing")) }
            return (200, Data(#"{"ok":true,"purged":0}"#.utf8))
        case "manifest":
            let paths = json?["entries"]?.array?.compactMap { $0["path"]?.string } ?? []
            lock.withLock { _log.append("manifest"); _manifests.append(paths) }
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

nonisolated final class DebugCloudPairings: CloudPairingStore, @unchecked Sendable {
    private let lock = NSLock()
    private var pairing: CloudPairing?
    init(_ pairing: CloudPairing? = nil) { self.pairing = pairing }
    func load() -> CloudPairing? { lock.withLock { pairing } }
    func save(_ pairing: CloudPairing) throws { lock.withLock { self.pairing = pairing } }
}

extension CloudModel {
    /// A model that touches neither the person's Keychain nor their cloud: a fake cloud.
    static func makeDebug(store: WorkspaceStore, server: DebugCloudServer) -> CloudModel {
        CloudModel(store: store, pairings: DebugCloudPairings(), makeTransport: { _, _ in server })
    }
}

extension CloudModel {
    /// Debug builds only. `-devCloudLive` (with `-devWorkspace` on a disposable workspace): the app as it is, with the cloud copy on against the server and device token in the environment
    /// (`NOAHOS_DEV_CLOUD_URL`, `NOAHOS_DEV_CLOUD_TOKEN`), with the pairing in memory, so that the person's Keychain is not touched.
    static func makeLive(store: WorkspaceStore) -> CloudModel? {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["NOAHOS_DEV_CLOUD_URL"], let token = env["NOAHOS_DEV_CLOUD_TOKEN"] else { return nil }
        return CloudModel(store: store, pairings: DebugCloudPairings(CloudPairing(server: url, token: token, isOn: true)))
    }
}

extension WorkspaceStore {
    /// Debug builds only. `-devCloud` (with `-devWorkspace` on a disposable workspace of a few notes, inside the app's container) drives the real `CloudModel`, the one Settings shows, against a
    /// fake cloud that can be held, made to fail, or made to ask for a confirmation: what Settings' buttons do while a copy is under way, and that the model never stays "syncing".
    func runCloudScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notes.count >= 2 && !isIndexing }) else { s.check("the workspace was read", false); s.finish() }
            try? await Task.sleep(for: .seconds(4))      // a workspace opened for the first time is given a note or two, and its index is not to change under the check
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
            s.check("…having asked for contributions first, then told the cloud what it holds", server.log.starts(with: ["pending", "settings:copying", "manifest"]) && model.report?.inScope == index.notes.count)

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
            s.check("a removal of many notes is held back and the person is asked", await s.wait(10) { model.confirmation == CloudSyncEngine.Confirmation(count: 30, total: 40, folders: [.init(name: "", notes: 1)]) })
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

            // 6. What AI tools added in the cloud is applied to the workspace by a run, and the list Settings shows follows the cloud.
            let before = server.log.filter { $0 == "manifest" }.count
            server.offerNote(id: "dev/1", title: "From the cloud", folder: "AI/Inbox", text: "---\nsource: \"Claude\"\n---\n\nAdded while the Mac was off.\n")
            model.syncNow()
            s.check("a contribution made in the cloud is written to the workspace by a run", await s.wait(10) { FileManager.default.fileExists(atPath: self.workspaceURL!.appendingPathComponent("AI/Inbox/From the cloud.md").path) })
            s.check("…and acknowledged as applied, and the model says when", await s.wait(10) { server.log.contains("ack:applied") && model.lastApplied != nil && model.applied?.applied == 1 })
            s.check("…and the workspace is read again, so the note is in it", await s.wait(10) { index.notesByID["AI/Inbox/From the cloud.md"] != nil })
            s.check("…and the copy was still compared with the workspace in that run", await s.wait(10) { server.log.filter { $0 == "manifest" }.count > before })
            s.check("…with the new note already in what the Mac said it holds (else the cloud would take it out of the copy)", server.manifests.count > before && server.manifests[before].contains("AI/Inbox/From the cloud.md"))
            _ = await settled()
            s.check("…and the text is as the cloud rendered it", (try? String(contentsOf: workspaceURL!.appendingPathComponent("AI/Inbox/From the cloud.md"), encoding: .utf8)) == "---\nsource: \"Claude\"\n---\n\nAdded while the Mac was off.\n")

            server.listing(#"{"items":[{"id":"dev/2","tool":"create_note","kind":"create","source":"ChatGPT","status":"failed","path":"Areas/Gone.md","title":"Gone","lastError":"The folder is no longer allowed.","attempts":5,"createdAt":"2026-12-24T10:00:00Z","canRetry":true,"canPutInInbox":true}],"counts":{"failed":1}}"#)
            model.syncNow()
            s.check("a contribution that could not be added is listed with its reason", await s.wait(10) { model.contributions.items.first?.lastError == "The folder is no longer allowed." } && model.contributions.items.first?.canPutInInbox == true)
            _ = await settled()
            let manifestsBefore = server.log.filter { $0 == "manifest" }.count
            model.resolve(model.contributions.items[0], .inbox)
            s.check("Put in Inbox tells the cloud", await s.wait(10) { server.log.contains("resolve:inbox") })
            _ = await s.wait(10) { !model.isSyncing }
            model.resolve(model.contributions.items[0], .retry)
            s.check("Retry tells the cloud", await s.wait(10) { server.log.contains("resolve:retry") })
            _ = await settled()
            s.check("…and a choice only looks at the contributions again, not at every note", server.log.filter { $0 == "manifest" }.count == manifestsBefore)
            model.resolve(model.contributions.items[0], .dismiss)
            s.check("Dismiss tells the cloud", await s.wait(10) { server.log.contains("resolve:dismiss") })
            _ = await settled()

            // A cloud that does not answer for the contributions: said, not stuck, and the copy is still brought up to date.
            server.failingPending = true
            let manifestsWhileFailing = server.log.filter { $0 == "manifest" }.count
            model.syncNow()
            s.check("a failure to ask for contributions is said", await s.wait(10) { model.contributionProblem != nil })
            s.check("…and the model is not left syncing, and the copy was still compared", await settled() && server.log.filter { $0 == "manifest" }.count > manifestsWhileFailing)
            server.failingPending = false
            model.syncNow()
            s.check("…and the next run clears it", await s.wait(10) { model.contributionProblem == nil && !model.isSyncing })

            // The inbox: with chosen folders that leave it out, AI tools cannot add notes, and Settings offers the fix.
            s.check("with all folders the inbox is not left out", !model.inboxIsLeftOut)
            model.setFolders(["Areas"]); model.setCopiesAll(false)
            s.check("with chosen folders that leave out the inbox, it is said", model.inboxIsLeftOut)
            model.includeInbox()
            s.check("including it fixes that", !model.inboxIsLeftOut && model.settings.cloudFolders.contains("AI/Inbox"))
            model.setCopiesAll(true)

            // 7. Turning it off for good stops everything.
            model.turnOff(deletingCopy: false)
            let calls = server.log.count
            model.settingsChanged(); model.workspaceOpened()
            try? await Task.sleep(for: .seconds(6))
            s.check("with it off, a settings change or a workspace opening sends nothing", server.log.count == calls)
            s.finish()
        }
    }
}

extension WorkspaceStore {
    /// Debug builds only. `-devCareer` (with `-devWorkspace` on a disposable workspace): the real `CareerModel`, the one Settings' switch drives, against a fake cloud, with a connection set and with none: whether
    /// the switch can be turned on, stays on, and is in the state file.
    func runCareerScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notes.count >= 2 && !isIndexing }) else { s.check("the workspace was read", false); s.finish() }
            updateState { $0.career = CareerSettings() }      // a workspace used before may have been left with it on
            let cloud = CloudModel.makeDebug(store: self, server: DebugCloudServer())
            let career = CareerModel(store: self, cloud: cloud)
            s.check("it starts off", !career.settings.enabled)
            s.check("with no connection the switch cannot be turned on", !career.canTurnOn)
            career.setEnabled(true)
            s.check("…and asking anyway changes nothing", !career.settings.enabled)

            cloud.serverAddress = "http://127.0.0.1:9"
            cloud.saveToken("debug-token")
            s.check("with an address and a token (and a workspace) it can", career.canTurnOn)
            career.setEnabled(true)
            s.check("turning it on takes at once", career.settings.enabled)
            try? await Task.sleep(for: .seconds(3))
            s.check("…and it is still on three seconds later (problem: \(career.problem ?? "none"))", career.settings.enabled)
            settings.flush()
            let onDisk = workspaceURL.flatMap { WorkspaceStateFile.onDisk(in: $0) }
            s.check("…and the state file says so", onDisk?.career.enabled == true)
            settings.refresh()
            try? await Task.sleep(for: .seconds(2))
            s.check("…and it is on after the file is read again", career.settings.enabled)
            career.setEnabled(false)
            s.check("turning it off takes", !career.settings.enabled)
            s.finish()
        }
    }
}
#endif
