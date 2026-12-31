import Testing
import Foundation
@testable import NoahOSCore

/// The Mac's side of the cloud copy, over invented notes in a scratch workspace (never the person's own). `CloudSyncServerTests` runs it against the real cloud functions.
@Suite struct CloudScopeTests {
    private func scope(_ edit: (inout MCPSettings) -> Void = { _ in }) -> CloudScope {
        var s = MCPSettings()
        edit(&s)
        return CloudScope(s)
    }

    @Test func allFoldersIsTheDefaultOnceItIsOnAndOlderFilesGetIt() throws {
        #expect(MCPSettings().cloudAll && MCPSettings().cloudFolders.isEmpty)
        let older = try JSONDecoder().decode(MCPSettings.self, from: Data("{\"readAll\":true}".utf8))
        #expect(older.cloudAll && older.cloudFolders.isEmpty)
        var s = MCPSettings(); s.cloudAll = false; s.cloudFolders = ["Areas"]
        let round = try JSONDecoder().decode(MCPSettings.self, from: JSONEncoder().encode(s))
        #expect(round == s)
        s.movedFolder(from: "Areas", to: "Life")
        #expect(s.cloudFolders == ["Life"])
    }

    @Test func allFoldersMeansEveryNoteATooCouldReadAndNothingHidden() {
        let all = scope()
        #expect(all.includes("Areas/Health/Sleep.md") && all.includes("Scratchpad.md") && all.includes("Meetings/2026/Call.md"))
        #expect(!all.includes(".noahos/state.json") && !all.includes(".trash/Old.md") && !all.includes("Areas/.hidden/x.md") && !all.includes("Areas/Photo.png"))
    }

    @Test func chosenFoldersAreTheOnlyOnesAndTheyNeverReachBeyondWhatToolsMayRead() {
        let chosen = scope { $0.cloudAll = false; $0.cloudFolders = ["Areas", "Meetings"] }
        #expect(chosen.includes("Areas/Health/Sleep.md") && chosen.includes("Meetings/Call.md"))
        #expect(!chosen.includes("Projects/Alpha/Plan.md") && !chosen.includes("Scratchpad.md"))
        // Tools may read only Areas: Meetings is chosen for the copy but is not copied.
        let narrow = scope { $0.cloudAll = false; $0.cloudFolders = ["Areas", "Meetings"]; $0.readAll = false; $0.writeAll = false; $0.readFolders = ["Areas"] }
        #expect(narrow.includes("Areas/Health/Sleep.md") && !narrow.includes("Meetings/Call.md"))
        // All folders, but tools may read only Areas.
        let onlyReadable = scope { $0.readAll = false; $0.writeAll = false; $0.readFolders = ["Areas"] }
        #expect(onlyReadable.includes("Areas/x.md") && !onlyReadable.includes("Private/Diary.md") && onlyReadable.includes("AI/Inbox/Made.md"))
    }

    @Test func theInstructionNotesAreCopiedOnlyWhenTheChoiceIncludesThem() {
        let narrow = { (all: Bool, folders: [String]) in self.scope { $0.cloudAll = all; $0.cloudFolders = folders; $0.readAll = false; $0.writeAll = false; $0.readFolders = ["Areas"] } }
        #expect(narrow(true, []).includes("AI/Instructions/General.md"))
        #expect(!narrow(false, ["Areas"]).includes("AI/Instructions/General.md"))
        #expect(narrow(false, ["AI/Instructions"]).includes("AI/Instructions/General.md"))
    }

    @Test func thePreviewCountsWhatWouldBeCopiedByTopLevelFolder() {
        let workspace = ScratchWorkspace()
        workspace.write("Areas/A.md", "aaa"); workspace.write("Areas/B/C.md", "cc"); workspace.write("Meetings/M.md", "m"); workspace.write("Root.md", "r")
        let index = WorkspaceIndexer.build(root: workspace.root)
        let all = scope().preview(of: index)
        #expect(all.notes == 4 && all.bytes == 3 + 2 + 1 + 1)
        #expect(all.folders.map(\.name) == ["", "Areas", "Meetings"] && all.folders.map(\.notes) == [1, 2, 1])
        let chosen = scope { $0.cloudAll = false; $0.cloudFolders = ["Meetings"] }.preview(of: index)
        #expect(chosen.notes == 1 && chosen.folders.map(\.name) == ["Meetings"])
    }

    @Test func theLinksHashIsEmptyForNoLinksAndChangesWithThem() {
        #expect(CloudWire.linksHash([]) == "")
        #expect(CloudWire.linksHash(["A.md"]) != CloudWire.linksHash(["A.md", "B.md"]))
        #expect(CloudWire.linksHash(["A.md"]).count == 16)
    }
}

@Suite struct CloudSyncEngineTests {
    /// Records what the engine sends and answers as a scripted cloud.
    final class Script: CloudTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        private var _bodies: [String: Data] = [:]
        var calls: [String] { lock.withLock { _calls } }
        func body(of operation: String) -> JSONValue? { lock.withLock { _bodies[operation] }.flatMap(JSONValue.parse) }
        var manifest = #"{"need":[],"needLinks":[],"stale":["Gone.md"],"unchanged":0,"outOfScope":0}"#
        var status = 200
        var ledgerStatus = 200
        var notesAnswer = #"{"stored":0,"rejected":[]}"#
        var settingsAnswer = #"{"ok":true,"purged":0}"#
        func count(_ operation: String) -> Int { calls.filter { $0 == operation }.count }
        func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
            lock.withLock { _calls.append(operation); _bodies[operation] = body }
            switch operation {
            case "ledger": return (ledgerStatus, Data(#"{"ok":true}"#.utf8))
            case "settings": return (200, Data(settingsAnswer.utf8))
            case "manifest": return (200, Data(manifest.utf8))
            case "notes": return (200, Data(notesAnswer.utf8))
            case "remove": return (status, Data(#"{"ok":false,"needsConfirmation":true,"count":30,"total":40,"removed":0}"#.utf8))
            default: return (200, Data(#"{"stored":0,"rejected":[]}"#.utf8))
            }
        }
    }

    @Test func removalsWaitForAWorkspaceShownWholeAndAreNeverAskedForAnEmptyOne() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a")
        let index = WorkspaceIndexer.build(root: workspace.root)
        let script = Script()
        let engine = CloudSyncEngine(transport: script)
        let held = try await engine.sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: false))
        #expect(held.removalsHeldBack && !script.calls.contains("remove"))
        let empty = try await engine.sync(.init(root: workspace.root, index: .empty, settings: MCPSettings(), scanComplete: true))
        #expect(empty.removalsHeldBack && !script.calls.contains("remove"))
        let whole = try await engine.sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: true))
        #expect(script.calls.contains("remove") && whole.confirmation == CloudSyncEngine.Confirmation(count: 30, total: 40, folders: [.init(name: "", notes: 1)]) && whole.removed == 0)
    }

    @Test func aHeldBackRemovalSaysWhichFoldersItsNotesAreIn() {
        let folders = CloudSyncEngine.folders(of: ["Areas/Health/A.md", "Areas/Health/Deep/B.md", "Projects/Alpha/C.md", "Top.md", "Areas/Health/D.md", "Projects/Beta/E.md"])
        #expect(folders.map(\.name) == ["Areas/Health", "", "Projects/Alpha", "Projects/Beta"])
        #expect(folders.map(\.notes) == [3, 1, 1, 1])
        #expect(CloudFolderCount.list(folders, limit: 2) == "Areas/Health (3), Notes at the top (1), and 2 other folders")
        #expect(CloudFolderCount.list(folders) == "Areas/Health (3), Notes at the top (1), Projects/Alpha (1), Projects/Beta (1)")
    }

    @Test func thePhoneSendsOnlyNotesNeverTheSettingsTheLedgerOrARemoval() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a")
        let index = WorkspaceIndexer.build(root: workspace.root)
        let script = Script()
        script.manifest = #"{"need":["Areas/A.md"],"needLinks":[],"stale":["Gone.md"],"unchanged":0,"outOfScope":0}"#
        script.notesAnswer = #"{"stored":1,"rejected":[]}"#
        let report = try await CloudSyncEngine(transport: script).sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: true, notesOnly: true))
        #expect(script.calls == ["manifest", "notes"])
        #expect(report.uploaded == 1 && report.removed == 0 && !report.removalsHeldBack)
    }

    /// The phone lists only what changed since the cloud last had it, asks nothing when nothing did, and lists every note again on its first run and at least hourly.
    @Test func thePhoneListsOnlyWhatChangedAndAsksNothingWhenNothingDid() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a"); workspace.write("Areas/B.md", "b")
        let script = Script()
        script.manifest = #"{"need":[],"needLinks":[],"stale":[],"unchanged":2,"outOfScope":0}"#
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_000_000) }
        let clock = Clock()
        let engine = CloudSyncEngine(transport: script, now: { clock.now })
        func run() async throws { _ = try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: MCPSettings(), scanComplete: true, notesOnly: true)) }
        func listedPaths() -> [String] { script.body(of: "manifest")?["entries"]?.array?.compactMap { $0["path"]?.string }.sorted() ?? [] }

        try await run()
        #expect(listedPaths() == ["Areas/A.md", "Areas/B.md"])      // the first run lists every note
        try await run()
        #expect(script.count("manifest") == 1)      // nothing changed: nothing asked
        workspace.write("Areas/B.md", "b, longer now")
        try await run()
        #expect(script.count("manifest") == 2 && listedPaths() == ["Areas/B.md"])
        clock.now += CloudSyncEngine.wholeListingInterval
        try await run()
        #expect(script.count("manifest") == 3 && listedPaths() == ["Areas/A.md", "Areas/B.md"])
    }

    /// A note not on the phone (an iCloud stub) is said in a whole listing, but does not make every later run ask the cloud for nothing.
    @Test func aNoteNotOnThePhoneDoesNotMakeEveryRunAsk() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a"); workspace.write("Areas/.B.md.icloud", "stub")
        let script = Script()
        script.manifest = #"{"need":[],"needLinks":[],"stale":[],"unchanged":1,"outOfScope":0}"#
        let engine = CloudSyncEngine(transport: script)
        let index = WorkspaceIndexer.build(root: workspace.root)
        #expect(index.notesByID["Areas/B.md"]?.contentSkipped == true)
        _ = try await engine.sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: true, notesOnly: true))
        #expect(script.body(of: "manifest")?["entries"]?.array?.count == 2)
        let again = try await engine.sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: true, notesOnly: true))
        #expect(script.count("manifest") == 1 && again.unavailable == 1)
    }

    /// A note the cloud asked for and was not sent (here, one it refused) is listed again on the phone's next run, so it is said each time and sent once there is room.
    @Test func aNoteNotTakenIsListedAgainOnThePhone() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a")
        let script = Script()
        script.manifest = #"{"need":["Areas/A.md"],"needLinks":[],"stale":[],"unchanged":0,"outOfScope":0}"#
        script.notesAnswer = #"{"stored":0,"rejected":[{"path":"Areas/A.md","reason":"the cloud copy is full (free storage limit)"}]}"#
        let engine = CloudSyncEngine(transport: script)
        let index = WorkspaceIndexer.build(root: workspace.root)
        _ = try await engine.sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: true, notesOnly: true))
        let again = try await engine.sync(.init(root: workspace.root, index: index, settings: MCPSettings(), scanComplete: true, notesOnly: true))
        #expect(script.count("manifest") == 2 && again.rejected.map(\.path) == ["Areas/A.md"])
    }

    @Test func aNoteTooLargeForTheCopyIsLeftOutAndSaidSo() async throws {
        let workspace = ScratchWorkspace()
        workspace.write("Areas/Small.md", "small")
        workspace.write("Areas/Huge.md", String(repeating: "x", count: CloudSyncEngine.maxNoteBytes + 1))
        let script = Script()
        script.manifest = #"{"need":[],"needLinks":[],"stale":[],"unchanged":1,"outOfScope":0}"#
        let report = try await CloudSyncEngine(transport: script).sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: MCPSettings(), scanComplete: true))
        #expect(report.tooLarge == ["Areas/Huge.md"])
        let listed = script.body(of: "manifest")?["entries"]?.array?.compactMap { $0["path"]?.string } ?? []
        #expect(listed == ["Areas/Small.md"])   // not listed, so the cloud drops an older copy of it rather than keep serving it
    }

    @Test func theWorkspacesLedgerIsToldToTheCloudOnceWhetherOrNotItsNotesAreStillThere() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a")
        let now = Date()
        _ = try MCPLedgerFile.update(in: workspace.root) {
            $0.record("in/1", .init(path: "Areas/A.md", sha: String(repeating: "a", count: 64), at: now, source: "Claude", tool: "append_to_note"))
            $0.record("out/1", .init(path: "Private/B.md", sha: String(repeating: "b", count: 64), at: now, source: "Claude", tool: "create_note"))
        }
        var settings = MCPSettings(); settings.cloudAll = false; settings.cloudFolders = ["Areas"]
        let script = Script()
        script.manifest = #"{"need":[],"needLinks":[],"stale":[],"unchanged":1,"outOfScope":0}"#
        let engine = CloudSyncEngine(transport: script)
        let input = CloudSyncEngine.Input(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: settings, scanComplete: true)
        _ = try await engine.sync(input)
        let sent = script.body(of: "ledger")?["entries"]?.array ?? []
        #expect(sent.compactMap { $0["id"]?.string } == ["in/1", "out/1"])      // "Private/B.md" is not in the copy and is not even a note any more: its id still goes
        #expect(sent.first?["path"]?.string == "Areas/A.md" && sent.first?["tool"]?.string == "append_to_note" && sent.first?["sha"]?.string == String(repeating: "a", count: 64))
        #expect(sent.allSatisfy { $0["body"] == nil && $0["text"] == nil })      // no note text goes with it
        _ = try await engine.sync(input)
        #expect(script.calls.filter { $0 == "ledger" }.count == 1)      // told once, not at every sync
        let old = Script(); old.ledgerStatus = 404      // a cloud that does not know of it yet: the copy still goes on, and the ledger is offered again next time
        old.manifest = script.manifest
        let older = CloudSyncEngine(transport: old)
        _ = try await older.sync(input); _ = try await older.sync(input)
        #expect(old.calls.filter { $0 == "ledger" }.count == 2 && old.calls.filter { $0 == "manifest" }.count == 2)
        let before = try Data(contentsOf: MCPLedgerFile.url(in: workspace.root))
        _ = try await engine.sync(input)
        #expect(try Data(contentsOf: MCPLedgerFile.url(in: workspace.root)) == before)      // the workspace's ledger is only read
    }

    @Test func turningTheCopyOffAndDeletingItSendsNoLedger() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/A.md", "a")
        _ = try MCPLedgerFile.update(in: workspace.root) { $0.record("k", .init(path: "Areas/A.md", sha: String(repeating: "a", count: 64), at: Date(), source: "Claude", tool: "create_note")) }
        var nothing = MCPSettings(); nothing.cloudAll = false; nothing.cloudFolders = []
        let script = Script()
        script.manifest = #"{"need":[],"needLinks":[],"stale":[],"unchanged":0,"outOfScope":0}"#
        _ = try await CloudSyncEngine(transport: script).sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: nothing, scanComplete: true))
        #expect(script.count("settings") == 1 && script.count("ledger") == 0)
    }

    @Test func aNoteTheCloudRefusedIsSaidEachTimeButNotSentAgainUntilThereIsRoom() async throws {
        let workspace = ScratchWorkspace(); workspace.write("Areas/Big.md", "big")
        let script = Script()
        script.manifest = #"{"need":["Areas/Big.md"],"needLinks":[],"stale":[],"unchanged":0,"outOfScope":0}"#
        script.notesAnswer = #"{"stored":0,"rejected":[{"path":"Areas/Big.md","reason":"the cloud copy is full (free storage limit)"}]}"#
        let engine = CloudSyncEngine(transport: script)
        let input = CloudSyncEngine.Input(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: MCPSettings(), scanComplete: true)
        let first = try await engine.sync(input)
        #expect(first.rejected.map(\.reason) == ["the cloud copy is full (free storage limit)"] && script.count("notes") == 1)
        let second = try await engine.sync(input)
        #expect(second.rejected.count == 1 && script.count("notes") == 1)      // said again, not sent again
        script.settingsAnswer = #"{"ok":true,"purged":3}"#      // the copy shrank: there may be room
        _ = try await engine.sync(input)
        #expect(script.count("notes") == 2)
        workspace.write("Areas/Big.md", "edited")      // an edited note is a new text, and is tried again
        script.settingsAnswer = #"{"ok":true,"purged":0}"#
        _ = try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: MCPSettings(), scanComplete: true))
        #expect(script.count("notes") == 3)
    }

    @Test func theSettingsTheCloudIsToldAreTheWorkspacesWithNothingSecret() async throws {
        var settings = MCPSettings()
        settings.provider = MCPOAuthSettings(issuer: "https://noahos.authkit.app", audience: "client_X", allowedSubjects: ["user_1"], scope: .contribute)
        settings.cloudAll = false; settings.cloudFolders = ["Areas"]
        let json = try CloudWire.settingsJSON(settings, timeZone: "Europe/Paris")
        #expect(json["cloudAll"]?.bool == false && json["cloudFolders"]?.array?.first?.string == "Areas")
        #expect(json["provider"]?["allowedSubjects"]?.array?.first?.string == "user_1" && json["timeZone"]?.string == "Europe/Paris")
        #expect(json["defaultInstructions"]?.string == MCPInstructions.defaultGeneral)
        let keys = Set(json.object.map { Array($0.keys) } ?? [])
        #expect(keys.isSubset(of: ["readAll", "writeAll", "readFolders", "writeFolders", "inboxFolder", "instructionsFolder", "provider", "publicURL", "cloudAll", "cloudFolders", "namesComplete", "timeZone", "defaultInstructions"]))
    }

    @Test func aRefusedTokenIsSaidInPlainWords() async throws {
        struct Refusing: CloudTransport { func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) { (401, Data("{}".utf8)) } }
        let workspace = ScratchWorkspace()
        await #expect(throws: CloudError.self) { _ = try await CloudSyncEngine(transport: Refusing()).sync(.init(root: workspace.root, index: .empty, settings: MCPSettings(), scanComplete: true)) }
        do { _ = try await CloudSyncEngine(transport: Refusing()).sync(.init(root: workspace.root, index: .empty, settings: MCPSettings(), scanComplete: true)) }
        catch { #expect((error as? CloudError)?.message.contains("device token") == true) }
    }

    @Test func theServerAddressIsHttpsOrThisMacAndNothingElse() {
        #expect(URLSessionCloudTransport.serverURL("https://noahos.vercel.app/")?.absoluteString == "https://noahos.vercel.app")
        #expect(URLSessionCloudTransport.serverURL("http://127.0.0.1:3000") != nil)
        #expect(URLSessionCloudTransport.serverURL("http://example.com") == nil)
        #expect(URLSessionCloudTransport.serverURL("https://user:pw@example.com") == nil)
        #expect(URLSessionCloudTransport.serverURL("not a url") == nil)
    }
}

/// Against the real cloud functions, run locally by `cloud/scripts/dev-server.ts` (a fresh server each time): set `NOAHOS_CLOUD_TEST_URL` and `NOAHOS_CLOUD_TEST_TOKEN`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOAHOS_CLOUD_TEST_URL"] != nil), .serialized) struct CloudSyncServerTests {
    private let env = ProcessInfo.processInfo.environment

    private func transport() -> URLSessionCloudTransport {
        URLSessionCloudTransport(server: URLSessionCloudTransport.serverURL(env["NOAHOS_CLOUD_TEST_URL"]!)!, token: env["NOAHOS_CLOUD_TEST_TOKEN"]!)
    }

    private func serverNotes(_ t: URLSessionCloudTransport) async throws -> Int {
        let (_, data) = try await t.post("status", body: Data("{}".utf8))
        return JSONValue.parse(data)?["notes"]?.int ?? -1
    }

    /// Only against `cloud/scripts/dev-server.ts`, which also takes `POST /dev/call` (a tool called as a signed-in AI client would): set `NOAHOS_CLOUD_TEST_DEV` too.
    private func asAnAI(_ name: String, _ args: JSONValue) async throws -> JSONValue {
        var request = URLRequest(url: URL(string: env["NOAHOS_CLOUD_TEST_URL"]!)!.appendingPathComponent("dev/call"))
        request.httpMethod = "POST"
        request.httpBody = JSONValue.object(["name": .string(name), "args": args]).data()
        let (data, _) = try await URLSession.shared.data(for: request)
        return JSONValue.parse(data)?["value"] ?? .null
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOAHOS_CLOUD_TEST_DEV"] != nil))
    func anIdTheMacsOwnMCPAcceptedBeforeIsADuplicateInTheCloudAfterTheNextSync() async throws {
        let t = transport()
        let workspace = ScratchWorkspace()
        workspace.write("Areas/Garden.md", "Tomatoes.\n")
        let settings = MCPSettings()
        _ = try MCPLedgerFile.update(in: workspace.root) {
            $0.record("old/1", .init(path: "AI/Inbox/Old.md", sha: String(repeating: "c", count: 64), at: Date(timeIntervalSinceNow: -86_400), source: "Claude", tool: "create_note"))
            $0.record("old/2", .init(path: "Areas/Garden.md", sha: String(repeating: "d", count: 64), at: Date(timeIntervalSinceNow: -86_400), source: "Claude", tool: "append_to_note"))
            $0.record("content:" + DiskState.hash(Data(("Old\nNo id given.").utf8)), .init(path: "AI/Inbox/Old.md", sha: String(repeating: "c", count: 64), at: Date(timeIntervalSinceNow: -86_400), source: "Claude", tool: "create_note"))
        }
        let engine = CloudSyncEngine(transport: t)
        _ = try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: settings, scanComplete: true))
        let again = try await asAnAI("create_note", ["title": "Old", "content": "Made earlier through the Mac.", "source": "Claude", "contribution_id": "old/1"])
        #expect(again["status"]?.string == "duplicate" && again["path"]?.string == "AI/Inbox/Old.md" && again["note_deleted"]?.bool == true)      // the note is not there: deleted, and not made again
        let updated = try await asAnAI("create_note", ["title": "Old", "content": "Changed my mind.", "source": "Claude", "contribution_id": "old/1", "on_duplicate": "update"])
        #expect(updated["status"]?.string == "duplicate" && updated["note_deleted"]?.bool == true)
        let appendAgain = try await asAnAI("append_to_note", ["path": "Areas/Garden.md", "content": "Added earlier.", "source": "Claude", "contribution_id": "old/2"])
        #expect(appendAgain["status"]?.string == "duplicate")
        let noId = try await asAnAI("create_note", ["title": "Old", "content": "No id given.", "source": "Claude"])      // an AI that sends no id: the text decides
        #expect(noId["status"]?.string == "duplicate" && noId["note_deleted"]?.bool == true)
        let (_, status) = try await t.post("status", body: Data("{}".utf8))
        #expect(JSONValue.parse(status)?["pending"]?.int == 0)
        var off = settings; off.cloudAll = false
        _ = try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: off, scanComplete: true))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOAHOS_CLOUD_TEST_DEV"] != nil))
    func whatAnAIAddsInTheCloudIsReadAtOnceThenAppliedOnTheMacAndTheCopyAgrees() async throws {
        let t = transport()
        let workspace = ScratchWorkspace()
        workspace.write("Areas/Garden.md", "Tomatoes.\n")
        let settings = MCPSettings()
        let engine = CloudSyncEngine(transport: t)
        func sync() async throws -> CloudSyncEngine.Report {
            try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: settings, scanComplete: true))
        }
        let first = try await sync()
        #expect(first.uploaded == 1 && first.rejected.isEmpty)

        // The Mac is off: an AI tool adds a note and a section, and reads the note back at once.
        let created = try await asAnAI("create_note", ["title": "Sleep review", "content": "Slept badly twice.", "source": "Claude", "kind": "observation", "contribution_id": "e2e/1", "related": ["Garden"]])
        #expect(created["status"]?.string == "created" && created["path"]?.string == "AI/Inbox/Sleep review.md" && created["sync"]?.string == "pending")
        let appended = try await asAnAI("append_to_note", ["path": "Areas/Garden.md", "content": "Water daily.", "source": "Claude", "contribution_id": "e2e/2", "kind": "next_step"])
        #expect(appended["status"]?.string == "appended")
        let readBack = try await asAnAI("read_note", ["path": "AI/Inbox/Sleep review.md"])
        #expect(readBack["text"]?.string?.contains("Slept badly twice.") == true && readBack["linked_from"]?.array?.isEmpty == true)
        let (_, before) = try await t.post("status", body: Data("{}".utf8))
        #expect(JSONValue.parse(before)?["pending"]?.int == 2)
        #expect(workspace.read("AI/Inbox/Sleep review.md") == nil)      // nothing is in the workspace until the Mac runs

        // The Mac runs: it applies both, and says how each ended.
        let done = try await CloudContributionApplier(transport: t).run(.init(root: workspace.root, settings: settings))
        #expect(done.applied == 2 && done.total == 2)
        let note = try #require(workspace.read("AI/Inbox/Sleep review.md"))
        #expect(note.hasPrefix("---\nsource: \"Claude\"\nkind: observation\n") && note.contains("contribution_id: \"e2e/1\"") && note.hasSuffix("Slept badly twice.\n\n## Related\n\n- [[Garden]]\n"))
        let garden = try #require(workspace.read("Areas/Garden.md"))
        #expect(garden.hasPrefix("Tomatoes.\n\n## Next Step from Claude, ") && garden.hasSuffix("Water daily.\n"))
        let (_, after) = try await t.post("status", body: Data("{}".utf8))
        #expect(JSONValue.parse(after)?["pending"]?.int == 0)
        let ledger = try MCPLedgerFile.load(in: workspace.root)
        #expect(ledger.entries["e2e/1"]?.path == "AI/Inbox/Sleep review.md" && ledger.entries["e2e/2"]?.tool == "append_to_note")

        // The copy agrees with the workspace: what the cloud showed is what the Mac wrote, so there is nothing to send.
        let second = try await sync()
        #expect(second.uploaded == 0 && second.rejected.isEmpty && second.removed == 0 && second.inScope == 2)
        let ids = try await serverNotes(t)
        #expect(ids == 2)

        // A repeat of either is a duplicate, whether made again in the cloud or offered to the Mac again.
        #expect(try await asAnAI("create_note", ["title": "Sleep review", "content": "Slept badly twice.", "source": "Claude", "contribution_id": "e2e/1"])["status"]?.string == "duplicate")
        #expect(try await CloudContributionApplier(transport: t).run(.init(root: workspace.root, settings: settings)).total == 0)

        // Cleaning up: nothing is in scope any more.
        var off = settings; off.cloudAll = false
        _ = try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: off, scanComplete: true))
    }

    @Test func aWholeWorkspaceIsCopiedThenOnlyWhatChangesAndWhatIsGoneIsRemoved() async throws {
        let t = transport()
        let workspace = ScratchWorkspace()
        workspace.write("Areas/Health/Sleep.md", "# Sleep\nBad on Sundays.\n")
        workspace.write("Areas/Health/Running.md", "Training. See [[Sleep]].\n")
        workspace.write("Meetings/Call.md", "Notes from a call, café.\n")
        workspace.write("Scratchpad.md", "Root.\n")
        var settings = MCPSettings()
        let engine = CloudSyncEngine(transport: t)
        func run(confirm: Bool = false, complete: Bool = true) async throws -> CloudSyncEngine.Report {
            try await engine.sync(.init(root: workspace.root, index: WorkspaceIndexer.build(root: workspace.root), settings: settings, scanComplete: complete, confirmRemovals: confirm))
        }

        let first = try await run()
        #expect(first.inScope == 4 && first.uploaded == 4 && first.removed == 0 && first.rejected.isEmpty)
        let afterFirst = try await serverNotes(t)
        #expect(afterFirst == 4)

        let again = try await run()
        #expect(again.uploaded == 0 && again.unchanged == 4)

        workspace.write("Areas/Health/Sleep.md", "# Sleep\nBetter now.\n")
        let edited = try await run()
        #expect(edited.uploaded == 1 && edited.unchanged == 3)

        // A new note that links to Running changes Running's links and nothing of its text.
        workspace.write("Areas/New.md", "About [[Running]].\n")
        let linked = try await run()
        #expect(linked.uploaded == 1 && linked.unchanged == 3)   // New.md is sent; Running only has its links refreshed

        // A folder left out of the choice goes from the copy.
        settings.cloudAll = false; settings.cloudFolders = ["Areas"]
        let narrowed = try await run()
        #expect(narrowed.purged == 2 && narrowed.inScope == 3)   // Meetings/Call.md and Scratchpad.md
        let afterNarrowing = try await serverNotes(t)
        #expect(afterNarrowing == 3)

        // A note removed from the workspace leaves the copy, but not from a scan that is not whole.
        try FileManager.default.removeItem(at: workspace.root.appendingPathComponent("Areas/New.md"))
        let held = try await run(complete: false)
        let afterHeld = try await serverNotes(t)
        #expect(held.removed == 0 && held.removalsHeldBack && afterHeld == 3)
        let removed = try await run()
        let afterRemoval = try await serverNotes(t)
        #expect(removed.removed == 1 && afterRemoval == 2)

        // A note the workspace shows but cannot read now (an iCloud file not downloaded) is neither sent nor taken for gone.
        let folder = workspace.root.appendingPathComponent("Areas/Health")
        try FileManager.default.moveItem(at: folder.appendingPathComponent("Sleep.md"), to: folder.appendingPathComponent(".Sleep.md.icloud"))
        let unavailable = try await run()
        let whileAway = try await serverNotes(t)
        #expect(unavailable.unavailable == 1 && unavailable.removed == 0 && whileAway == 2)
        try FileManager.default.moveItem(at: folder.appendingPathComponent(".Sleep.md.icloud"), to: folder.appendingPathComponent("Sleep.md"))
        let back = try await run()
        #expect(back.unavailable == 0 && back.removed == 0)

        // Turning the copy off for good: nothing is in scope any more.
        settings.cloudAll = false; settings.cloudFolders = []
        let off = try await run()
        let afterOff = try await serverNotes(t)
        #expect(off.purged == 2 && afterOff == 0)
    }
}

/// Writes what the Swift MCP tools answer over an invented workspace, with the notes as the cloud is sent them, for `cloud/test/parity.test.ts` to replay
/// against the cloud copy: `NOAHOS_WRITE_GOLDEN=<path to cloud/test/golden/mcp.json> swift test --filter CloudGolden`. Run it again when a tool's behavior changes.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOAHOS_WRITE_GOLDEN"] != nil)) struct CloudGolden {
    private static let longNote = (1...120).map { "Line \($0) of a long note about gardens and sleep." }.joined(separator: "\n") + "\n"

    /// The invented workspace every golden scenario starts from, with distinct modification times so that "newest first" has one answer.
    static func populate(_ workspace: ScratchWorkspace) throws {
        workspace.write("Areas/Health/Sleep.md", "---\ntags: [health]\n---\n# Sleep\nThe person sleeps badly on Sundays. See [[Running]].\n")
        workspace.write("Areas/Health/Running.md", "Training for a 10k. Café stops, naïve pacing.\n")
        workspace.write("Areas/Garden.md", Self.longNote)
        workspace.write("Areas/Plan.md", "The area plan, links to [[Health/Sleep]] and [[Projects/Alpha/Plan]].\n")
        workspace.write("Projects/Alpha/Plan.md", "The plan for the sleep project.\n")
        workspace.write("Projects/Beta/Plan.md", "Another plan, about running.\n")
        workspace.write("Private/Diary.md", "A secret about sleep. [[Sleep]]\n")
        workspace.write("Meetings/2026/Weekly Sync.md", "Notes from the weekly sync. Decided: sleep more.\n")
        workspace.write("Scratchpad.md", "Root note. Remember to sleep.\n")
        workspace.write("Ünïcode/Zażółć gęślą.md", "Polish pangram, sleep optional.\n")
        workspace.write("AI/Instructions/General.md", "---\nupdated: today\n---\n\nBe kind. Search before creating.\n")
        workspace.write("AI/Instructions/Goals review.md", "Review the goals each week.\n")
        workspace.write("AI/Instructions/Meeting notes.md", "Summarize meetings.\n")
        workspace.write("AI/Inbox/From AI.md", "Something an AI wrote.\n")
        // Distinct modification times, so that "newest first" has one answer.
        var when = Date(timeIntervalSince1970: 1_796_000_000)
        for path in ["Areas/Health/Sleep.md", "Areas/Health/Running.md", "Areas/Garden.md", "Areas/Plan.md", "Projects/Alpha/Plan.md", "Projects/Beta/Plan.md", "Private/Diary.md",
                     "Meetings/2026/Weekly Sync.md", "Scratchpad.md", "Ünïcode/Zażółć gęślą.md", "AI/Instructions/General.md", "AI/Instructions/Goals review.md",
                     "AI/Instructions/Meeting notes.md", "AI/Inbox/From AI.md"] {
            try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: workspace.root.appendingPathComponent(path).path)
            when.addTimeInterval(3600)
        }
    }

    private func scenario(_ name: String, _ edit: (inout MCPSettings) -> Void) async throws -> JSONValue {
        let h = MCPTests.Harness()
        edit(&h.settings)
        let workspace = h.workspace
        try Self.populate(workspace)

        let index = WorkspaceIndexer.build(root: workspace.root)
        let scope = CloudScope(h.settings)
        var uploads: [JSONValue] = []
        for note in index.notes where scope.includes(note.id) {
            let (data, state) = NoteWriter.read(workspace.root.appendingPathComponent(note.id))!
            let upload = CloudSyncEngine.upload(for: note, data: data, sha: state.sha256, index: index, scope: scope)
            uploads.append(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(upload)))
        }

        var calls: [JSONValue] = []
        func record(_ method: String, _ params: JSONValue = [:]) async {
            let answer = await h.rpc(method, params, as: h.reader)
            calls.append(["method": .string(method), "params": params, "result": answer["result"] ?? .null, "error": answer["error"] ?? .null])
        }
        func tool(_ name: String, _ args: JSONValue = [:]) async { await record("tools/call", ["name": .string(name), "arguments": args]) }

        await record("initialize", ["protocolVersion": "2025-06-18", "clientInfo": ["name": "golden", "version": "1"]])
        await record("tools/list")
        await record("prompts/list")
        await record("prompts/get", ["name": "noahos_instructions", "arguments": ["topic": "goals-review"]])
        await record("resources/list")
        await tool("get_instructions")
        await tool("get_instructions", ["topic": "Goals review"])
        await tool("get_instructions", ["topic": "meeting_notes"])
        await tool("get_instructions", ["topic": "nope"])
        await tool("get_context")
        for query in ["sleep", "SLEEP running", "cafe", "naive pacing", "zazolc", "plan", "gardens", "nonexistent", "decided sleep", "a"] { await tool("search_notes", ["query": .string(query)]) }
        await tool("search_notes", ["query": "sleep", "limit": 2])
        await tool("search_notes", ["query": "sleep", "folder": "Areas"])
        await tool("search_notes", ["query": "sleep", "folder": "Areas/Health"])
        await tool("search_notes", ["query": "sleep", "folder": "Private"])
        await tool("search_notes", ["query": "sleep", "folder": "../etc"])
        await tool("search_notes", ["query": " "])
        await tool("list_notes")
        for folder in ["Areas", "Areas/Health", "areas", "Projects", "Private", "Meetings", "AI/Inbox", "AI", "Nope", ".hidden", "Areas//Health"] { await tool("list_notes", ["folder": .string(folder)]) }
        await tool("list_notes", ["folder": "Areas", "limit": 2, "offset": 1])
        for path in ["Areas/Health/Sleep.md", "Areas/Health/Sleep", "areas/health/sleep", "Sleep", "Running", "Plan", "Alpha/Plan", "Projects/Alpha/Plan", "Scratchpad", "Scratchpad.md",
                     "Zażółć gęślą", "Private/Diary.md", "AI/Instructions/General.md", "AI/Inbox/From AI.md", "Nope", "../Scratchpad.md", ".noahos/state.json", ""] {
            await tool("read_note", ["path": .string(path)])
        }
        await tool("read_note", ["path": "Areas/Garden.md", "max_chars": 500])
        await tool("read_note", ["path": "Areas/Garden.md"])
        await tool("nope")
        let settings = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(h.settings))
        return ["name": .string(name), "settings": try CloudWire.settingsJSON(h.settings), "uploads": .array(uploads), "calls": .array(calls),
                "now": .string(ISO8601DateFormatter().string(from: h.clock)), "raw": settings]
    }

    // MARK: Contributions

    /// Records what the contribution tools answer, and the note each one wrote, in order, with the person's own changes between them.
    final class Recorder {
        let h: MCPTests.Harness
        var steps: [JSONValue] = []
        let writer = MCPPrincipal(label: "ChatGPT", scope: .contribute)
        init(_ h: MCPTests.Harness) { self.h = h }

        @discardableResult func tool(_ name: String, _ args: JSONValue = [:]) async -> JSONValue {
            let answer = await h.rpc("tools/call", ["name": .string(name), "arguments": args], as: writer)
            let text = answer["result"]?["content"]?.array?.first?["text"]?.string ?? ""
            let value = JSONValue.parse(Data(text.utf8)) ?? .null
            var step: [String: JSONValue] = ["op": "call", "name": .string(name), "args": args, "isError": .bool(answer["result"]?["isError"]?.bool ?? false), "value": value]
            if ["created", "appended", "updated"].contains(value["status"]?.string ?? ""), let path = value["path"]?.string, let note = h.workspace.read(path) { step["note"] = .string(note) }
            steps.append(.object(step))
            if ["create_note", "append_to_note"].contains(name) { clock(h.clock.addingTimeInterval(1)) }      // each contribution has a time of its own, so that "newest first" has one answer
            return value
        }
        func clock(_ date: Date) { h.clock = date; steps.append(["op": "clock", "at": .string(ISO8601DateFormatter().string(from: date))]) }
        func edit(_ path: String, _ text: String) { h.workspace.write(path, text); steps.append(["op": "edit", "path": .string(path), "text": .string(text)]) }
        func remove(_ path: String) { try? FileManager.default.removeItem(at: h.workspace.root.appendingPathComponent(path)); steps.append(["op": "remove", "path": .string(path)]) }
    }

    private func writeScenario(_ name: String, _ edit: (inout MCPSettings) -> Void, _ script: (Recorder) async throws -> Void) async throws -> JSONValue {
        let h = MCPTests.Harness()
        edit(&h.settings)
        try Self.populate(h.workspace)
        let index = WorkspaceIndexer.build(root: h.workspace.root)
        let scope = CloudScope(h.settings)
        var uploads: [JSONValue] = []
        for note in index.notes where scope.includes(note.id) {
            let (data, state) = NoteWriter.read(h.workspace.root.appendingPathComponent(note.id))!
            uploads.append(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(CloudSyncEngine.upload(for: note, data: data, sha: state.sha256, index: index, scope: scope))))
        }
        let start = ISO8601DateFormatter().string(from: h.clock)
        let recorder = Recorder(h)
        try await script(recorder)
        return ["name": .string(name), "settings": try CloudWire.settingsJSON(h.settings, namesComplete: uploads.count == index.notes.count), "uploads": .array(uploads), "steps": .array(recorder.steps), "now": .string(start)]
    }

    @Test func writeTheContributionScenarios() async throws {
        let open = try await writeScenario("everything open") { _ in } _: { r in
            let created = await r.tool("create_note", ["title": "Sleep review", "content": "Slept badly twice.", "source": "Claude", "kind": "observation", "contribution_id": "review/1",
                                                       "related": ["Running", "Areas/Health/Sleep.md", "Nope", "[[Plan]]"], "properties": ["goal": "Health", "mood": "two\nlines"]])
            _ = created
            await r.tool("create_note", ["title": "Sleep review", "content": "Slept badly twice.", "source": "Claude", "contribution_id": "review/1"])
            await r.tool("create_note", ["title": "Sleep review", "content": "Different words.", "source": "Claude", "contribution_id": "review/1"])
            await r.tool("create_note", ["title": "Weekly thoughts", "content": "Café and naïve plans.", "source": "ChatGPT"])
            await r.tool("create_note", ["title": "Weekly thoughts", "content": "Café and naïve plans.", "source": "ChatGPT"])
            await r.tool("create_note", ["title": "Sleep review", "content": "Another review.", "source": "Claude", "kind": "next_step", "contribution_id": "review/2"])
            await r.tool("create_note", ["title": "Running", "content": "About running.", "source": "Claude", "folder": "Areas/Health", "contribution_id": "run/1"])
            await r.tool("create_note", ["title": "Case", "content": "Spelled by the workspace.", "source": "Claude", "folder": "areas/health", "contribution_id": "case/1"])
            await r.tool("create_note", ["title": "Secret", "content": "Private folder.", "source": "Claude", "folder": "Private", "contribution_id": "priv/1"])
            await r.tool("create_note", ["title": "Deep", "content": "A new folder.", "source": "Claude", "folder": "New/Deep/Folder", "contribution_id": "deep/1"])
            await r.tool("create_note", ["title": "Plan.md", "content": "Suffix typed.", "source": "Claude", "contribution_id": "suffix/1"])
            await r.tool("create_note", ["title": "  Spaced  ", "content": "  Padded.\n\n", "source": "  Claude  ", "contribution_id": "  spaced/1  "])
            await r.tool("create_note", ["title": "Ünïcode ñame", "content": "Accents.", "source": "Claude", "contribution_id": "accents/1", "related": ["zazolc"]])
            // What is refused, and in which words.
            await r.tool("create_note", ["title": "x", "content": "  ", "source": "Claude"])
            await r.tool("create_note", ["title": "x", "content": "y", "source": .string(String(repeating: "s", count: 61))])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "a\nb"])
            await r.tool("create_note", ["title": "x", "content": "y"])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "kind": "joke"])
            for title in ["a/b", "a:b", ".hidden", "   ", "", String(repeating: "é", count: 101)] { await r.tool("create_note", ["title": .string(title), "content": "y", "source": "Claude"]) }
            for folder in ["../x", ".hidden", "A//B", "/abs", "a/./b"] { await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "folder": .string(folder)]) }
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "on_duplicate": "replace"])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "properties": ["source": "x"]])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "properties": ["1bad": "x"]])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "properties": ["a": 1]])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "properties": ["a": .string(String(repeating: "p", count: 501))]])
            var many: [String: JSONValue] = [:]
            for i in 0..<11 { many["p\(i)"] = "v" }
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "properties": .object(many)])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "contribution_id": .string(String(repeating: "i", count: 201))])
            await r.tool("create_note", ["title": "x", "content": "y", "source": "Claude", "contribution_id": "a\nb"])
            await r.tool("create_note", ["title": "x", "content": .string(String(repeating: "c", count: 100_001)), "source": "Claude"])

            // Replacing the AI's own text.
            r.clock(Date(timeIntervalSince1970: 1_797_000_600))
            await r.tool("create_note", ["title": "Updating", "content": "Original.", "source": "Claude", "contribution_id": "upd/1", "kind": "fact"])
            r.clock(Date(timeIntervalSince1970: 1_797_086_400))
            await r.tool("create_note", ["title": "Updating", "content": "Changed.", "source": "Claude", "contribution_id": "upd/1", "kind": "fact", "on_duplicate": "update"])
            await r.tool("create_note", ["title": "Updating", "content": "Changed.", "source": "Claude", "contribution_id": "upd/1", "kind": "fact", "on_duplicate": "update"])
            await r.tool("create_note", ["title": "Updating", "content": "Changed again.", "source": "Claude", "contribution_id": "upd/1", "on_duplicate": "skip"])
            await r.tool("create_note", ["title": "Not keyed", "content": "Original.", "source": "Claude"])
            await r.tool("create_note", ["title": "Not keyed", "content": "Original.", "source": "Claude", "on_duplicate": "update"])
            await r.tool("create_note", ["title": "Fresh", "content": "New.", "source": "Claude", "contribution_id": "fresh/1", "on_duplicate": "update"])
            // The person edits it: their edit wins.
            if let current = r.h.workspace.read("AI/Inbox/Updating.md") { r.edit("AI/Inbox/Updating.md", current + "\nThe person's own line.\n") }
            await r.tool("create_note", ["title": "Updating", "content": "Changed a third time.", "source": "Claude", "contribution_id": "upd/1", "on_duplicate": "update"])
            // A note the person removed is not made again.
            await r.tool("create_note", ["title": "Gone", "content": "Soon removed.", "source": "Claude", "contribution_id": "gone/1"])
            r.remove("AI/Inbox/Gone.md")
            await r.tool("create_note", ["title": "Gone", "content": "Soon removed.", "source": "Claude", "contribution_id": "gone/1"])
            await r.tool("create_note", ["title": "Gone", "content": "Soon removed.", "source": "Claude", "contribution_id": "gone/1", "on_duplicate": "update"])

            // Adding to a note.
            let read = await r.tool("read_note", ["path": "Areas/Health/Sleep.md"])
            let version = read["version"] ?? ""
            await r.tool("append_to_note", ["path": "Sleep", "content": "Slept well on Monday.", "source": "Claude", "kind": "next_step", "contribution_id": "ap/1", "expected_version": version])
            await r.tool("append_to_note", ["path": "Sleep", "content": "Slept well on Monday.", "source": "Claude", "kind": "next_step", "contribution_id": "ap/1"])
            await r.tool("append_to_note", ["path": "Areas/Health/Sleep.md", "content": "Other words.", "source": "Claude", "contribution_id": "ap/1"])
            await r.tool("append_to_note", ["path": "Areas/Health/Sleep.md", "content": "A second section.", "source": "ChatGPT", "expected_version": version])
            await r.tool("append_to_note", ["path": "Areas/Health/Sleep.md", "content": "A third section.", "source": "ChatGPT"])
            await r.tool("append_to_note", ["path": "Areas/Health/Sleep.md", "content": "A third section.", "source": "ChatGPT"])
            await r.tool("append_to_note", ["path": "Areas/Garden.md", "content": "Line 1 of a long note about gardens and sleep.", "source": "Claude"])
            await r.tool("append_to_note", ["path": "Areas/Garden.md", "content": "Compost.", "source": "Claude", "kind": "learning", "contribution_id": "garden/1"])
            await r.tool("append_to_note", ["path": "Scratchpad", "content": "At the root.", "source": "Claude", "contribution_id": "root/1"])
            await r.tool("append_to_note", ["path": "Private/Diary.md", "content": "Private.", "source": "Claude", "contribution_id": "diary/1"])
            await r.tool("append_to_note", ["path": "Nope", "content": "x", "source": "Claude"])
            await r.tool("append_to_note", ["path": "", "content": "x", "source": "Claude"])
            await r.tool("append_to_note", ["path": "Sleep", "content": "x", "source": "Claude", "expected_version": "0000"])
            await r.tool("append_to_note", ["path": "Sleep", "content": " ", "source": "Claude"])
            await r.tool("append_to_note", ["path": ".noahos/state.json", "content": "x", "source": "Claude"])
            // The same contribution through both tools shares one key.
            await r.tool("append_to_note", ["path": "Areas/Plan.md", "content": "Shared key.", "source": "Claude", "contribution_id": "review/1"])
            await r.tool("create_note", ["title": "Shared", "content": "Shared key.", "source": "Claude", "contribution_id": "ap/1"])

            // What the tools now show.
            await r.tool("get_context")
            await r.tool("list_notes", ["folder": "AI/Inbox"])
            await r.tool("search_notes", ["query": "slept well"])
            await r.tool("read_note", ["path": "AI/Inbox/Sleep review"])
            await r.tool("read_note", ["path": "Areas/Health/Sleep.md"])
        }

        let restricted = try await writeScenario("tools may write only in Areas") { $0.writeAll = false; $0.writeFolders = ["Areas"] } _: { r in
            await r.tool("create_note", ["title": "In Areas", "content": "Allowed.", "source": "Claude", "folder": "Areas/Health", "contribution_id": "a/1"])
            await r.tool("create_note", ["title": "In Areas", "content": "Allowed.", "source": "Claude", "folder": "areas", "contribution_id": "a/2"])
            await r.tool("create_note", ["title": "Elsewhere", "content": "Refused.", "source": "Claude", "folder": "Projects", "contribution_id": "p/1"])
            await r.tool("create_note", ["title": "Inbox", "content": "Default.", "source": "Claude", "contribution_id": "i/1"])
            await r.tool("create_note", ["title": "Root", "content": "Refused.", "source": "Claude", "folder": "AI", "contribution_id": "i/2"])
            await r.tool("append_to_note", ["path": "Areas/Garden.md", "content": "Allowed.", "source": "Claude", "contribution_id": "g/1"])
            await r.tool("append_to_note", ["path": "Projects/Alpha/Plan.md", "content": "Refused.", "source": "Claude", "contribution_id": "g/2"])
            await r.tool("append_to_note", ["path": "AI/Inbox/Inbox.md", "content": "Allowed in the inbox.", "source": "Claude", "contribution_id": "g/3"])
            await r.tool("get_context")
        }
        let readable = try await writeScenario("tools read Areas, write the inbox") { $0.writeAll = false; $0.readAll = false; $0.readFolders = ["Areas"] } _: { r in
            await r.tool("create_note", ["title": "Related", "content": "See.", "source": "Claude", "contribution_id": "r/1", "related": ["Areas/Plan.md", "Projects/Alpha/Plan.md", "Private/Diary.md"]])
            await r.tool("append_to_note", ["path": "Areas/Plan.md", "content": "Refused: read only.", "source": "Claude"])
            await r.tool("get_context")
        }
        let out = JSONValue.object(["scenarios": [open, restricted, readable]])
        let path = (ProcessInfo.processInfo.environment["NOAHOS_WRITE_GOLDEN"]! as NSString).deletingLastPathComponent + "/writes.json"
        try out.prettyText().write(toFile: path, atomically: true, encoding: .utf8)
    }

    @Test func writeTheScenarios() async throws {
        let open = try await scenario("everything open") { _ in }
        let narrow = try await scenario("tools may read only Areas and the inbox") { $0.readAll = false; $0.writeAll = false; $0.readFolders = ["Areas"] }
        let chosen = try await scenario("everything open, only Areas and Meetings copied") { $0.cloudAll = false; $0.cloudFolders = ["Areas", "Meetings"] }
        let out = JSONValue.object(["scenarios": [open, narrow, chosen]])
        let path = ProcessInfo.processInfo.environment["NOAHOS_WRITE_GOLDEN"]!
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try out.prettyText().write(toFile: path, atomically: true, encoding: .utf8)
    }
}
