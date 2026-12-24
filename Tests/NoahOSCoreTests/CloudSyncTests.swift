import Testing
import Foundation
@testable import NoahOSCore

/// The Mac's side of the cloud copy, over invented notes in a scratch vault (never the person's own). `CloudSyncServerTests` runs it against the real cloud functions.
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
        let vault = ScratchVault()
        vault.write("Areas/A.md", "aaa"); vault.write("Areas/B/C.md", "cc"); vault.write("Meetings/M.md", "m"); vault.write("Root.md", "r")
        let index = VaultIndexer.build(root: vault.root)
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
        func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
            lock.withLock { _calls.append(operation); _bodies[operation] = body }
            switch operation {
            case "settings": return (200, Data(#"{"ok":true,"purged":0}"#.utf8))
            case "manifest": return (200, Data(manifest.utf8))
            case "remove": return (status, Data(#"{"ok":false,"needsConfirmation":true,"count":30,"total":40,"removed":0}"#.utf8))
            default: return (200, Data(#"{"stored":0,"rejected":[]}"#.utf8))
            }
        }
    }

    @Test func removalsWaitForAVaultShownWholeAndAreNeverAskedForAnEmptyOne() async throws {
        let vault = ScratchVault(); vault.write("Areas/A.md", "a")
        let index = VaultIndexer.build(root: vault.root)
        let script = Script()
        let engine = CloudSyncEngine(transport: script)
        let held = try await engine.sync(.init(root: vault.root, index: index, settings: MCPSettings(), scanComplete: false))
        #expect(held.removalsHeldBack && !script.calls.contains("remove"))
        let empty = try await engine.sync(.init(root: vault.root, index: .empty, settings: MCPSettings(), scanComplete: true))
        #expect(empty.removalsHeldBack && !script.calls.contains("remove"))
        let whole = try await engine.sync(.init(root: vault.root, index: index, settings: MCPSettings(), scanComplete: true))
        #expect(script.calls.contains("remove") && whole.confirmation == CloudSyncEngine.Confirmation(count: 30, total: 40) && whole.removed == 0)
    }

    @Test func aNoteTooLargeForTheCopyIsLeftOutAndSaidSo() async throws {
        let vault = ScratchVault()
        vault.write("Areas/Small.md", "small")
        vault.write("Areas/Huge.md", String(repeating: "x", count: CloudSyncEngine.maxNoteBytes + 1))
        let script = Script()
        script.manifest = #"{"need":[],"needLinks":[],"stale":[],"unchanged":1,"outOfScope":0}"#
        let report = try await CloudSyncEngine(transport: script).sync(.init(root: vault.root, index: VaultIndexer.build(root: vault.root), settings: MCPSettings(), scanComplete: true))
        #expect(report.tooLarge == ["Areas/Huge.md"])
        let listed = script.body(of: "manifest")?["entries"]?.array?.compactMap { $0["path"]?.string } ?? []
        #expect(listed == ["Areas/Small.md"])   // not listed, so the cloud drops an older copy of it rather than keep serving it
    }

    @Test func theSettingsTheCloudIsToldAreTheVaultsWithNothingSecret() async throws {
        var settings = MCPSettings()
        settings.provider = MCPOAuthSettings(issuer: "https://noahos.authkit.app", audience: "client_X", allowedSubjects: ["user_1"], scope: .contribute)
        settings.cloudAll = false; settings.cloudFolders = ["Areas"]
        let json = try CloudWire.settingsJSON(settings, timeZone: "Europe/Paris")
        #expect(json["cloudAll"]?.bool == false && json["cloudFolders"]?.array?.first?.string == "Areas")
        #expect(json["provider"]?["allowedSubjects"]?.array?.first?.string == "user_1" && json["timeZone"]?.string == "Europe/Paris")
        #expect(json["defaultInstructions"]?.string == MCPInstructions.defaultGeneral)
        let keys = Set(json.object.map { Array($0.keys) } ?? [])
        #expect(keys.isSubset(of: ["readAll", "writeAll", "readFolders", "writeFolders", "inboxFolder", "instructionsFolder", "provider", "publicURL", "cloudAll", "cloudFolders", "timeZone", "defaultInstructions"]))
    }

    @Test func aRefusedTokenIsSaidInPlainWords() async throws {
        struct Refusing: CloudTransport { func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) { (401, Data("{}".utf8)) } }
        let vault = ScratchVault()
        await #expect(throws: CloudError.self) { _ = try await CloudSyncEngine(transport: Refusing()).sync(.init(root: vault.root, index: .empty, settings: MCPSettings(), scanComplete: true)) }
        do { _ = try await CloudSyncEngine(transport: Refusing()).sync(.init(root: vault.root, index: .empty, settings: MCPSettings(), scanComplete: true)) }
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
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOAHOS_CLOUD_TEST_URL"] != nil)) struct CloudSyncServerTests {
    private let env = ProcessInfo.processInfo.environment

    private func transport() -> URLSessionCloudTransport {
        URLSessionCloudTransport(server: URLSessionCloudTransport.serverURL(env["NOAHOS_CLOUD_TEST_URL"]!)!, token: env["NOAHOS_CLOUD_TEST_TOKEN"]!)
    }

    private func serverNotes(_ t: URLSessionCloudTransport) async throws -> Int {
        let (_, data) = try await t.post("status", body: Data("{}".utf8))
        return JSONValue.parse(data)?["notes"]?.int ?? -1
    }

    @Test func aWholeVaultIsCopiedThenOnlyWhatChangesAndWhatIsGoneIsRemoved() async throws {
        let t = transport()
        let vault = ScratchVault()
        vault.write("Areas/Health/Sleep.md", "# Sleep\nBad on Sundays.\n")
        vault.write("Areas/Health/Running.md", "Training. See [[Sleep]].\n")
        vault.write("Meetings/Call.md", "Notes from a call, café.\n")
        vault.write("Scratchpad.md", "Root.\n")
        var settings = MCPSettings()
        let engine = CloudSyncEngine(transport: t)
        func run(confirm: Bool = false, complete: Bool = true) async throws -> CloudSyncEngine.Report {
            try await engine.sync(.init(root: vault.root, index: VaultIndexer.build(root: vault.root), settings: settings, scanComplete: complete, confirmRemovals: confirm))
        }

        let first = try await run()
        #expect(first.inScope == 4 && first.uploaded == 4 && first.removed == 0 && first.rejected.isEmpty)
        let afterFirst = try await serverNotes(t)
        #expect(afterFirst == 4)

        let again = try await run()
        #expect(again.uploaded == 0 && again.unchanged == 4)

        vault.write("Areas/Health/Sleep.md", "# Sleep\nBetter now.\n")
        let edited = try await run()
        #expect(edited.uploaded == 1 && edited.unchanged == 3)

        // A new note that links to Running changes Running's links and nothing of its text.
        vault.write("Areas/New.md", "About [[Running]].\n")
        let linked = try await run()
        #expect(linked.uploaded == 1 && linked.unchanged == 3)   // New.md is sent; Running only has its links refreshed

        // A folder left out of the choice goes from the copy.
        settings.cloudAll = false; settings.cloudFolders = ["Areas"]
        let narrowed = try await run()
        #expect(narrowed.purged == 2 && narrowed.inScope == 3)   // Meetings/Call.md and Scratchpad.md
        let afterNarrowing = try await serverNotes(t)
        #expect(afterNarrowing == 3)

        // A note removed from the vault leaves the copy, but not from a scan that is not whole.
        try FileManager.default.removeItem(at: vault.root.appendingPathComponent("Areas/New.md"))
        let held = try await run(complete: false)
        let afterHeld = try await serverNotes(t)
        #expect(held.removed == 0 && held.removalsHeldBack && afterHeld == 3)
        let removed = try await run()
        let afterRemoval = try await serverNotes(t)
        #expect(removed.removed == 1 && afterRemoval == 2)

        // A note the vault shows but cannot read now (an iCloud file not downloaded) is neither sent nor taken for gone.
        let folder = vault.root.appendingPathComponent("Areas/Health")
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

/// Writes what the Swift MCP tools answer over an invented vault, with the notes as the cloud is sent them, for `cloud/test/parity.test.ts` to replay
/// against the cloud copy: `NOAHOS_WRITE_GOLDEN=<path to cloud/test/golden/mcp.json> swift test --filter CloudGolden`. Run it again when a tool's behavior changes.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOAHOS_WRITE_GOLDEN"] != nil)) struct CloudGolden {
    private static let longNote = (1...120).map { "Line \($0) of a long note about gardens and sleep." }.joined(separator: "\n") + "\n"

    private func scenario(_ name: String, _ edit: (inout MCPSettings) -> Void) async throws -> JSONValue {
        let h = MCPTests.Harness()
        edit(&h.settings)
        let vault = h.vault
        vault.write("Areas/Health/Sleep.md", "---\ntags: [health]\n---\n# Sleep\nThe person sleeps badly on Sundays. See [[Running]].\n")
        vault.write("Areas/Health/Running.md", "Training for a 10k. Café stops, naïve pacing.\n")
        vault.write("Areas/Garden.md", Self.longNote)
        vault.write("Areas/Plan.md", "The area plan, links to [[Health/Sleep]] and [[Projects/Alpha/Plan]].\n")
        vault.write("Projects/Alpha/Plan.md", "The plan for the sleep project.\n")
        vault.write("Projects/Beta/Plan.md", "Another plan, about running.\n")
        vault.write("Private/Diary.md", "A secret about sleep. [[Sleep]]\n")
        vault.write("Meetings/2026/Weekly Sync.md", "Notes from the weekly sync. Decided: sleep more.\n")
        vault.write("Scratchpad.md", "Root note. Remember to sleep.\n")
        vault.write("Ünïcode/Zażółć gęślą.md", "Polish pangram, sleep optional.\n")
        vault.write("AI/Instructions/General.md", "---\nupdated: today\n---\n\nBe kind. Search before creating.\n")
        vault.write("AI/Instructions/Goals review.md", "Review the goals each week.\n")
        vault.write("AI/Instructions/Meeting notes.md", "Summarize meetings.\n")
        vault.write("AI/Inbox/From AI.md", "Something an AI wrote.\n")
        // Distinct modification times, so that "newest first" has one answer.
        var when = Date(timeIntervalSince1970: 1_796_000_000)
        for path in ["Areas/Health/Sleep.md", "Areas/Health/Running.md", "Areas/Garden.md", "Areas/Plan.md", "Projects/Alpha/Plan.md", "Projects/Beta/Plan.md", "Private/Diary.md",
                     "Meetings/2026/Weekly Sync.md", "Scratchpad.md", "Ünïcode/Zażółć gęślą.md", "AI/Instructions/General.md", "AI/Instructions/Goals review.md",
                     "AI/Instructions/Meeting notes.md", "AI/Inbox/From AI.md"] {
            try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: vault.root.appendingPathComponent(path).path)
            when.addTimeInterval(3600)
        }

        let index = VaultIndexer.build(root: vault.root)
        let scope = CloudScope(h.settings)
        var uploads: [JSONValue] = []
        for note in index.notes where scope.includes(note.id) {
            let (data, state) = NoteWriter.read(vault.root.appendingPathComponent(note.id))!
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
