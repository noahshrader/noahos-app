import Testing
import Foundation
import Security
@testable import NoahOSCore

/// The MCP server, driven by JSON-RPC bytes as a provider would drive it, over invented notes in a scratch workspace (never the person's own).
@Suite struct MCPTests {
    /// A workspace, its settings (changeable), the server on top of them, and what it was told to show.
    final class Harness: @unchecked Sendable {
        let workspace = ScratchWorkspace()
        private let lock = NSLock()
        private var _settings = MCPSettings()
        private var _events: [MCPEvent] = []
        private var _writes = 0
        var clock = Date(timeIntervalSince1970: 1_797_000_000)   // 2026-12-11, whatever the time zone
        var settings: MCPSettings { get { lock.withLock { _settings } } set { lock.withLock { _settings = newValue } } }
        var events: [MCPEvent] { lock.withLock { _events } }
        var writes: Int { lock.withLock { _writes } }
        private(set) var server: MCPServer!

        init() {
            let box = self
            let mcp = MCPWorkspace(
                root: workspace.root,
                index: { WorkspaceIndexer.build(root: box.workspace.root) },
                settings: { box.settings },
                didWrite: { box.lock.withLock { box._writes += 1 } },
                now: { box.clock })
            server = MCPServer(workspace: mcp, serverVersion: "test", onEvent: { e in box.lock.withLock { box._events.append(e) } })
        }

        let reader = MCPPrincipal(label: "Reader", scope: .read)
        let writer = MCPPrincipal(label: "ChatGPT connection", scope: .contribute)
        private var nextID = 1

        /// A JSON-RPC request's answer, parsed.
        func rpc(_ method: String, _ params: JSONValue = [:], as principal: MCPPrincipal? = nil) async -> JSONValue {
            nextID += 1
            let body = JSONValue.object(["jsonrpc": "2.0", "id": .int(nextID), "method": .string(method), "params": params]).data()
            guard case .json(let data) = await server.handle(body, as: principal ?? writer) else { return .null }
            return JSONValue.parse(data) ?? .null
        }

        /// A tool's answer: the JSON the model reads, and whether it was an error.
        func tool(_ name: String, _ arguments: JSONValue = [:], as principal: MCPPrincipal? = nil) async -> (value: JSONValue, isError: Bool) {
            let answer = await rpc("tools/call", ["name": .string(name), "arguments": arguments], as: principal)
            let text = answer["result"]?["content"]?.array?.first?["text"]?.string ?? ""
            return (JSONValue.parse(Data(text.utf8)) ?? .null, answer["result"]?["isError"]?.bool ?? false)
        }
    }

    private func harness(read: [String] = [], write: [String] = []) -> Harness {
        let h = Harness()
        h.settings.readAll = false
        h.settings.writeAll = false
        h.settings.readFolders = read
        h.settings.writeFolders = write
        h.workspace.write("Areas/Health/Sleep.md", "# Sleep\nThe person sleeps badly on Sundays.\n")
        h.workspace.write("Areas/Health/Running.md", "Training for a 10k.\n")
        h.workspace.write("Private/Diary.md", "A secret about sleep.\n")
        h.workspace.write("Projects/Alpha/Plan.md", "The plan for sleep project.\n")
        return h
    }

    // MARK: Protocol

    // MARK: Everything open

    @Test func theProviderAndPublicAddressTravelWithTheWorkspaceAndOlderFilesLoadWithoutThem() throws {
        var s = MCPSettings()
        s.provider = MCPOAuthSettings(issuer: "https://noahos.authkit.app", audience: "client_X", allowedSubjects: ["user_1"], scope: .contribute)
        s.publicURL = "https://notes.example.com"
        let round = try JSONDecoder().decode(MCPSettings.self, from: JSONEncoder().encode(s))
        #expect(round == s && round.provider.allowedSubjects == ["user_1"] && round.publicURL == "https://notes.example.com")
        // A file from before they were kept here has neither, and loads.
        let older = try JSONDecoder().decode(MCPSettings.self, from: Data("{\"readAll\":true,\"writeAll\":false}".utf8))
        #expect(older.provider == MCPOAuthSettings() && older.publicURL.isEmpty && older.readAll)
        // Through the whole state file, and a change made on another Mac is taken.
        var state = WorkspaceState(); state.mcp = s
        let back = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(back.mcp.provider.issuer == "https://noahos.authkit.app")
        var remote = WorkspaceState(); remote.mcp = s; remote.mcp.provider.allowedSubjects.append("user_2")
        #expect(WorkspaceState.merged(base: state, local: state, remote: remote).mcp.provider.allowedSubjects == ["user_1", "user_2"])
    }

    @Test func aNewWorkspaceStartsOpenAndAnOlderSettingsFileStaysNarrow() throws {
        #expect(MCPSettings().readAll && MCPSettings().writeAll)
        // Settings saved before the choice existed had nothing open by default, so they are not opened by the upgrade.
        let older = try JSONDecoder().decode(MCPSettings.self, from: Data("{\"readFolders\":[\"Areas\"]}".utf8))
        #expect(!older.readAll && !older.writeAll && older.readFolders == ["Areas"])
        let bare = try JSONDecoder().decode(MCPSettings.self, from: Data("{}".utf8))
        #expect(!bare.readAll && !bare.writeAll)
        // The choice is kept with the list, so going back to everything and again to chosen folders loses nothing.
        var s = MCPSettings(); s.readFolders = ["A"]; s.readAll = false
        let round = try JSONDecoder().decode(MCPSettings.self, from: JSONEncoder().encode(s))
        #expect(round == s && !round.readAll && round.readFolders == ["A"])
    }

    @Test func withEverythingOpenAnyNoteCanBeReadButNothingHiddenOrOutsideTheWorkspace() async {
        let h = harness()
        h.settings.readAll = true
        h.workspace.write("Scratchpad.md", "A note at the root.\n")
        h.workspace.write(".hidden/Secret.md", "No.\n")
        let diary = await h.tool("read_note", ["path": "Private/Diary.md"])
        #expect(!diary.isError)
        let root = await h.tool("read_note", ["path": "Scratchpad.md"])
        #expect(!root.isError)
        for path in [".hidden/Secret.md", "../x.md", "Private/../../x.md", "Areas/.git/x.md"] {
            let r = await h.tool("read_note", ["path": .string(path)])
            #expect(r.isError, "\(path)")
        }
        let found = await h.tool("search_notes", ["query": "secret"])
        #expect(found.value["results"]?.array?.contains { $0["path"]?.string == "Private/Diary.md" } == true)
        let context = await h.tool("get_context")
        #expect(context.value["read_everything"]?.bool == true)
        #expect(context.value["readable_folders"]?.array?.compactMap(\.string).contains("Private") == true)
    }

    @Test func withEverythingOpenToAddToANoteCanBeAddedToAndFoldersKeepTheirSpelling() async {
        let h = harness()
        h.settings.writeAll = true
        let appended = await h.tool("append_to_note", ["path": "Private/Diary.md", "content": "More.", "source": "ChatGPT"], as: MCPPrincipal(label: "ChatGPT", scope: .contribute))
        #expect(!appended.isError, "\(appended.value)")
        let text = (try? String(contentsOf: h.workspace.root.appendingPathComponent("Private/Diary.md"), encoding: .utf8)) ?? ""
        #expect(text.hasPrefix("A secret about sleep.\n") && text.contains("More."))
        // A different case names the folder that is there, and does not make a second one.
        let made = await h.tool("create_note", ["title": "Idea", "content": "x", "source": "ChatGPT", "folder": "projects/alpha"], as: MCPPrincipal(label: "ChatGPT", scope: .contribute))
        #expect(!made.isError)
        #expect(made.value["path"]?.string == "Projects/Alpha/Idea.md")
        // A read-only connection still adds nothing, and what is hidden is still not a place to write.
        let readOnly = await h.tool("create_note", ["title": "Nope", "content": "x", "source": "ChatGPT"], as: MCPPrincipal(label: "R", scope: .read))
        #expect(readOnly.isError)
        let hidden = await h.tool("create_note", ["title": "Nope", "content": "x", "source": "ChatGPT", "folder": ".noahos"], as: MCPPrincipal(label: "ChatGPT", scope: .contribute))
        #expect(hidden.isError)
    }

    @Test func narrowingAgainClosesWhatWasOpenAndEverythingIsTheOnlyWayBack() async {
        let h = harness(read: ["Areas/Health"])
        let narrow = await h.tool("read_note", ["path": "Private/Diary.md"])
        #expect(narrow.isError)
        h.settings.readAll = true
        let open = await h.tool("read_note", ["path": "Private/Diary.md"])
        #expect(!open.isError)
        h.settings.readAll = false
        let narrowed = await h.tool("read_note", ["path": "Private/Diary.md"])
        #expect(narrowed.isError)
    }

    @Test func initializeCarriesTheInstructionsAndNegotiatesTheVersion() async {
        let h = harness()
        let answer = await h.rpc("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "t", "version": "1"]])
        #expect(answer["result"]?["protocolVersion"]?.string == "2025-06-18")
        #expect(answer["result"]?["serverInfo"]?["name"]?.string == "noahos")
        #expect(answer["result"]?["instructions"]?.string?.contains("Understand before you contribute") == true)
        let unknown = await h.rpc("initialize", ["protocolVersion": "1999-01-01"])
        #expect(unknown["result"]?["protocolVersion"]?.string == MCPServer.supportedVersions[0])
    }

    @Test func notificationsAreAcceptedAndUnknownMethodsRefused() async {
        let h = harness()
        let note = JSONValue.object(["jsonrpc": "2.0", "method": "notifications/initialized"]).data()
        #expect(await h.server.handle(note, as: h.writer) == .accepted)
        let unknown = await h.rpc("nonsense")
        #expect(unknown["error"]?["code"]?.int == -32601)
        let batch = Data("[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}]".utf8)
        let batchReply = await h.server.handle(batch, as: h.writer)
        let badReply = await h.server.handle(Data("nope".utf8), as: h.writer)
        guard case .json(let data) = batchReply, case .json(let bad) = badReply else { Issue.record("no reply"); return }
        #expect(JSONValue.parse(data)?["error"]?["code"]?.int == -32600)
        #expect(JSONValue.parse(bad)?["error"]?["code"]?.int == -32700)
    }

    @Test func aReadConnectionSeesNoWriteTools() async {
        let h = harness()
        let read = await h.rpc("tools/list", as: h.reader)["result"]?["tools"]?.array?.compactMap { $0["name"]?.string } ?? []
        let write = await h.rpc("tools/list", as: h.writer)["result"]?["tools"]?.array?.compactMap { $0["name"]?.string } ?? []
        #expect(read == ["get_instructions", "get_context", "search_notes", "list_notes", "read_note"])
        #expect(write == read + ["create_note", "append_to_note"])
        let refused = await h.tool("create_note", ["title": "x", "content": "y", "source": "z"], as: h.reader)
        #expect(refused.isError)
        #expect(!h.workspace.exists("AI/Inbox/x.md"))
    }

    @Test func everyToolSaysWhetherItOnlyReadsAndNoneDeletes() async {
        let h = harness()
        let tools = await h.rpc("tools/list")["result"]?["tools"]?.array ?? []
        #expect(tools.count == 7)
        for tool in tools {
            let hints = tool["annotations"]
            #expect(hints?["destructiveHint"]?.bool == false)
            #expect(hints?["readOnlyHint"]?.bool == !["create_note", "append_to_note"].contains(tool["name"]?.string ?? ""))
            #expect(tool["inputSchema"]?["type"]?.string == "object")
        }
    }

    // MARK: What may be read

    @Test func nothingIsReadableUntilAFolderIsChosen() async {
        let h = harness()
        #expect((await h.tool("search_notes", ["query": "sleep"])).value["count"]?.int == 0)
        #expect((await h.tool("read_note", ["path": "Areas/Health/Sleep.md"])).isError)
        #expect((await h.tool("list_notes", ["folder": "Areas"])).isError)
    }

    @Test func aChosenFolderAndNoOtherCanBeSearchedListedAndRead() async {
        let h = harness(read: ["Areas/Health"])
        let found = await h.tool("search_notes", ["query": "sleep"]).value["results"]?.array?.compactMap { $0["path"]?.string }
        #expect(found == ["Areas/Health/Sleep.md"])   // not the Diary, not the project's plan
        let read = await h.tool("read_note", ["path": "Areas/Health/Sleep.md"])
        #expect(read.value["text"]?.string?.contains("badly on Sundays") == true)
        #expect(read.value["version"]?.string?.count == 64)
        #expect((await h.tool("read_note", ["path": "Private/Diary.md"])).isError)
        #expect((await h.tool("read_note", ["path": "Sleep"])).value["path"]?.string == "Areas/Health/Sleep.md")   // by name too
        #expect((await h.tool("read_note", ["path": "Diary"])).isError)
        let folders = await h.tool("list_notes").value["folders"]?.array?.compactMap { $0["path"]?.string }
        #expect(folders == ["Areas/Health", "AI/Inbox"])
        let listed = await h.tool("list_notes", ["folder": "Areas/Health"]).value
        #expect(listed["total"]?.int == 2)
    }

    @Test func aPathCannotLeaveTheFolderItIsGiven() async {
        let h = harness(read: ["Areas/Health"])
        for path in ["../Private/Diary.md", "Areas/Health/../../Private/Diary.md", "/etc/passwd", "Areas/Health/../Health/Sleep.md", ".noahos/state.json", "Areas/.hidden/x.md"] {
            #expect((await h.tool("read_note", ["path": .string(path)])).isError, "\(path)")
        }
        #expect((await h.tool("list_notes", ["folder": "Areas/Health/../../Private"])).isError)
        #expect((await h.tool("search_notes", ["query": "sleep", "folder": "Private"])).isError)
        // A different spelling of a permitted folder is the same folder, as on disk.
        #expect((await h.tool("list_notes", ["folder": "areas/health"])).value["total"]?.int == 2)
    }

    @Test func contextSaysWhatIsPermitted() async {
        let h = harness(read: ["Areas/Health"])
        let context = await h.tool("get_context").value
        #expect(context["inbox"]?.string == "AI/Inbox")
        #expect(context["can_contribute"]?.bool == true)
        #expect(context["readable_folders"]?.array?.compactMap(\.string) == ["Areas/Health", "AI/Inbox"])
        #expect(context["now"]?.string?.hasPrefix("2026-") == true)
    }

    // MARK: Contributing

    @Test func aContributionGoesToTheInboxWithWhereItCameFromAndLinksToWhatItRelatesTo() async {
        let h = harness(read: ["Areas/Health"])
        let made = await h.tool("create_note", [
            "title": "Sleep is slipping", "content": "Sleep was under six hours on three nights.", "source": "ChatGPT", "kind": "observation",
            "contribution_id": "goals-review/2026-W50", "related": ["Sleep", "[[Running]]", "Diary"], "properties": ["goal": "Health"],
        ])
        #expect(!made.isError)
        #expect(made.value["status"]?.string == "created")
        #expect(made.value["path"]?.string == "AI/Inbox/Sleep is slipping.md")
        #expect(made.value["unresolved_related"]?.array?.compactMap(\.string) == ["Diary"])   // not readable, so not linked, and not confirmed to exist
        let text = h.workspace.read("AI/Inbox/Sleep is slipping.md") ?? ""
        #expect(text.hasPrefix("---\nsource: \"ChatGPT\"\nkind: observation\ncontributed: 2026-"))
        #expect(text.contains("contribution_id: \"goals-review/2026-W50\""))
        #expect(text.contains("connection: \"ChatGPT connection\""))
        #expect(text.contains("goal: \"Health\""))
        #expect(text.contains("Sleep was under six hours on three nights."))
        #expect(text.contains("- [[Sleep]]") && text.contains("- [[Running]]") && !text.contains("Diary"))
        #expect(NoteProperties.layout(in: text as NSString, frontmatter: MarkdownBlocks.scan(text).frontmatter!) != nil)   // the app can show them as properties
        #expect(h.writes == 1)
        // What it made is the note's own: a link in the inbox note makes a backlink.
        let index = WorkspaceIndexer.build(root: h.workspace.root)
        #expect(index.backlinks["Areas/Health/Sleep.md"] == ["AI/Inbox/Sleep is slipping.md"])
    }

    @Test func theSameContributionTwiceIsOneNote() async {
        let h = harness()
        let args: JSONValue = ["title": "Weekly review", "content": "Progress.", "source": "Claude", "contribution_id": "weekly/2026-W50"]
        let first = await h.tool("create_note", args)
        let second = await h.tool("create_note", args)
        #expect(first.value["status"]?.string == "created")
        #expect(second.value["status"]?.string == "duplicate")
        #expect(second.value["path"]?.string == first.value["path"]?.string)
        #expect(!h.workspace.exists("AI/Inbox/Weekly review 2.md"))
        #expect(h.writes == 1)
        // Another title but the same id is still the same contribution; another id is another.
        let renamed = await h.tool("create_note", ["title": "Weekly review again", "content": "Progress, reworded.", "source": "Claude", "contribution_id": "weekly/2026-W50"])
        #expect(renamed.value["status"]?.string == "duplicate")
        let nextWeek = await h.tool("create_note", ["title": "Weekly review", "content": "More.", "source": "Claude", "contribution_id": "weekly/2026-W51"])
        #expect(nextWeek.value["path"]?.string == "AI/Inbox/Weekly review 2.md")   // the name was taken: nothing is overwritten
    }

    @Test func withoutAnIDTheSameWordsAreStillTheSameContribution() async {
        let h = harness()
        let args: JSONValue = ["title": "Idea", "content": "Try a walk after lunch.", "source": "ChatGPT"]
        #expect((await h.tool("create_note", args)).value["status"]?.string == "created")
        #expect((await h.tool("create_note", args)).value["status"]?.string == "duplicate")
        #expect((await h.tool("create_note", ["title": "Idea", "content": "Try a walk before dinner.", "source": "ChatGPT"])).value["status"]?.string == "created")
    }

    @Test func aNoteThePersonThrewAwayIsNotMadeAgain() async {
        let h = harness()
        let args: JSONValue = ["title": "Unwanted", "content": "Noise.", "source": "ChatGPT", "contribution_id": "daily/2026-12-10"]
        let made = await h.tool("create_note", args)
        try? FileManager.default.removeItem(at: h.workspace.root.appendingPathComponent(made.value["path"]?.string ?? "x"))
        let again = await h.tool("create_note", args)
        #expect(again.value["status"]?.string == "duplicate")
        #expect(again.value["note_deleted"]?.bool == true)
        #expect(!h.workspace.exists("AI/Inbox/Unwanted.md"))
    }

    @Test func updateReplacesOnlyTheProvidersOwnUneditedText() async {
        let h = harness()
        let id = "weekly/2026-W50"
        _ = await h.tool("create_note", ["title": "Review", "content": "First draft.", "source": "Claude", "contribution_id": .string(id)])
        h.clock.addTimeInterval(3600)
        let updated = await h.tool("create_note", ["title": "Review", "content": "Second draft.", "source": "Claude", "contribution_id": .string(id), "on_duplicate": "update"])
        #expect(updated.value["status"]?.string == "updated")
        var text = h.workspace.read("AI/Inbox/Review.md") ?? ""
        #expect(text.contains("Second draft.") && !text.contains("First draft.") && text.contains("updated: "))
        // The same text again changes nothing.
        let same = await h.tool("create_note", ["title": "Review", "content": "Second draft.", "source": "Claude", "contribution_id": .string(id), "on_duplicate": "update"])
        #expect(same.value["status"]?.string == "duplicate")
        // Once the person has edited it, it is theirs.
        h.workspace.write("AI/Inbox/Review.md", text + "\nMy own addition.\n")
        let refused = await h.tool("create_note", ["title": "Review", "content": "Third draft.", "source": "Claude", "contribution_id": .string(id), "on_duplicate": "update"])
        #expect(refused.value["status"]?.string == "duplicate")
        #expect(refused.value["edited_by_person"]?.bool == true)
        text = h.workspace.read("AI/Inbox/Review.md") ?? ""
        #expect(text.contains("My own addition.") && text.contains("Second draft.") && !text.contains("Third draft."))
    }

    @Test func aProviderMayOnlyPutANoteWhereThePersonAllowed() async {
        let h = harness(write: ["Projects/Alpha"])
        func make(_ folder: JSONValue) async -> (value: JSONValue, isError: Bool) {
            await h.tool("create_note", ["title": "T", "content": "C", "source": "S", "folder": folder, "contribution_id": .string("id-\(folder.string ?? "")")])
        }
        for folder in ["Areas/Health", "Private", "..", "../Escape", "Projects", "Projects/Alpha/../../Private", "/abs", ".noahos", "Projects/.hidden"] as [JSONValue] {
            #expect(await make(folder).isError, "\(folder.string ?? "")")
        }
        #expect(!h.workspace.exists("Escape/T.md") && !h.workspace.exists("Private/T.md") && !h.workspace.exists("Areas/Health/T.md"))
        #expect(await make("Projects/Alpha").value["path"]?.string == "Projects/Alpha/T.md")
        #expect(await make("projects/alpha/Sub").value["path"]?.string == "Projects/Alpha/Sub/T.md")   // spelled as the setting spells it
        #expect(await make("AI/Inbox").value["path"]?.string == "AI/Inbox/T.md")
    }

    @Test func aLinkInsideTheWorkspaceCannotLeadAWriteOutsideIt() async throws {
        let h = harness()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("noahos-outside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: h.workspace.root.appendingPathComponent("AI"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: h.workspace.root.appendingPathComponent("AI/Inbox"), withDestinationURL: outside)
        let made = await h.tool("create_note", ["title": "Escape", "content": "x", "source": "S"])
        #expect(made.isError)
        #expect((try FileManager.default.contentsOfDirectory(atPath: outside.path)).isEmpty)
    }

    @Test func theKindsAndNamesAreChecked() async {
        let h = harness()
        #expect((await h.tool("create_note", ["title": "A", "content": "C", "source": "S", "kind": "gossip"])).isError)
        #expect((await h.tool("create_note", ["title": "A/B", "content": "C", "source": "S"])).isError)
        #expect((await h.tool("create_note", ["title": ".hidden", "content": "C", "source": "S"])).isError)
        #expect((await h.tool("create_note", ["title": "A", "content": "  ", "source": "S"])).isError)
        #expect((await h.tool("create_note", ["title": "A", "content": "C"])).isError)   // no source
        #expect((await h.tool("create_note", ["title": "A", "content": "C", "source": "S", "properties": ["source": "forged"]])).isError)
        #expect((await h.tool("create_note", ["title": "A", "content": "C", "source": "S", "properties": ["bad key": "x"]])).isError)
        #expect(h.writes == 0)
    }

    @Test func manyAtOnceWithTheSameIDMakeOneNote() async {
        let h = harness()
        let results = await withTaskGroup(of: String?.self) { group in
            for _ in 0..<20 {
                group.addTask { await h.tool("create_note", ["title": "Race", "content": "Once.", "source": "S", "contribution_id": "race"]).value["status"]?.string }
            }
            return await group.reduce(into: [String?]()) { $0.append($1) }
        }
        #expect(results.filter { $0 == "created" }.count == 1)
        #expect(results.filter { $0 == "duplicate" }.count == 19)
        #expect(try! FileManager.default.contentsOfDirectory(atPath: h.workspace.root.appendingPathComponent("AI/Inbox").path).count == 1)
    }

    // MARK: Adding to a note

    @Test func aProviderAddsToANoteOnlyWhereItMayAndNeverChangesWhatIsThere() async {
        let h = harness(read: ["Areas/Health"], write: ["Projects/Alpha"])
        let before = h.workspace.read("Projects/Alpha/Plan.md") ?? ""
        let added = await h.tool("append_to_note", ["path": "Projects/Alpha/Plan.md", "content": "Decided to start in January.", "source": "ChatGPT", "kind": "decision", "contribution_id": "plan/1"])
        #expect(added.value["status"]?.string == "appended")
        let after = h.workspace.read("Projects/Alpha/Plan.md") ?? ""
        #expect(after.hasPrefix(before.trimmingCharacters(in: .newlines)))
        #expect(after.contains("## Decision from ChatGPT, 2026-12-"))
        #expect(after.hasSuffix("Decided to start in January.\n"))
        // Repeating it, with the id or with the same words, adds nothing.
        #expect((await h.tool("append_to_note", ["path": "Projects/Alpha/Plan.md", "content": "Decided to start in January.", "source": "ChatGPT", "contribution_id": "plan/1"])).value["status"]?.string == "duplicate")
        #expect((await h.tool("append_to_note", ["path": "Projects/Alpha/Plan.md", "content": "Decided to start in January.", "source": "ChatGPT"])).value["status"]?.string == "duplicate")
        #expect(h.workspace.read("Projects/Alpha/Plan.md") == after)
        // A note that may be read but not written, and one that may not be read, are refused.
        #expect((await h.tool("append_to_note", ["path": "Areas/Health/Sleep.md", "content": "x", "source": "S"])).isError)
        #expect((await h.tool("append_to_note", ["path": "Private/Diary.md", "content": "x", "source": "S"])).isError)
        #expect(h.workspace.read("Areas/Health/Sleep.md") == "# Sleep\nThe person sleeps badly on Sundays.\n")
    }

    @Test func anAppendToANoteThatChangedSinceItWasReadIsRefused() async {
        let h = harness(write: ["Projects/Alpha"])
        let version = await h.tool("read_note", ["path": "Projects/Alpha/Plan.md"]).value["version"]?.string ?? ""
        h.workspace.write("Projects/Alpha/Plan.md", "The person rewrote the plan.\n")
        let late = await h.tool("append_to_note", ["path": "Projects/Alpha/Plan.md", "content": "x", "source": "S", "expected_version": .string(version)])
        #expect(late.isError)
        #expect(h.workspace.read("Projects/Alpha/Plan.md") == "The person rewrote the plan.\n")
    }

    // MARK: Instructions

    @Test func theInstructionsAreNotesInTheWorkspaceAndTheDefaultIsOnlyAStart() async throws {
        let h = harness()
        let fallback = await h.tool("get_instructions").value
        #expect(fallback["instructions"]?.string?.contains("Respect what the person wrote") == true)
        #expect(fallback["topics"]?.array?.isEmpty == true)
        h.workspace.write("AI/Instructions/General.md", "---\ntitle: x\n---\nBe brief.\n")
        h.workspace.write("AI/Instructions/Goals review.md", "Weekly: compare with the plan.\n")
        let general = await h.tool("get_instructions").value
        #expect(general["instructions"]?.string == "Be brief.")
        #expect(general["topics"]?.array?.compactMap(\.string) == ["Goals review"])
        #expect((await h.tool("get_instructions", ["topic": "goals-review"])).value["instructions"]?.string == "Weekly: compare with the plan.")
        #expect((await h.tool("get_instructions", ["topic": "Nonsense"])).isError)
        let initialize = await h.rpc("initialize", ["protocolVersion": "2025-06-18"])
        #expect(initialize["result"]?["instructions"]?.string?.hasPrefix("Be brief.") == true)   // an edit shows at the next connection
        let prompt = await h.rpc("prompts/get", ["name": "noahos_instructions", "arguments": ["topic": "Goals review"]])
        #expect(prompt["result"]?["messages"]?.array?.first?["content"]?["text"]?.string?.contains("compare with the plan") == true)
    }

    // MARK: Activity and settings

    @Test func everyCallIsRecordedWithWhoMadeIt() async {
        let h = harness(read: ["Areas/Health"])
        _ = await h.tool("search_notes", ["query": "sleep"])
        _ = await h.tool("read_note", ["path": "Private/Diary.md"])
        let events = h.events
        #expect(events.map(\.tool) == ["search_notes", "read_note"])
        #expect(events.map(\.isError) == [false, true])
        #expect(events.allSatisfy { $0.connection == "ChatGPT connection" })
    }

    @Test func theSettingsFollowTheirFoldersAndLoadFromAnOlderFile() throws {
        var state = WorkspaceState()
        state.mcp.readFolders = ["Areas/Health"]
        state.mcp.writeFolders = ["Projects/Alpha"]
        state.mcp.inboxFolder = "AI/Inbox"
        state.movedFolder(from: "Areas/Health", to: "Archive/Health")
        state.movedFolder(from: "AI", to: "Inbox/AI")
        #expect(state.mcp.readFolders == ["Archive/Health"])
        #expect(state.mcp.inboxFolder == "Inbox/AI/Inbox")
        let round = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(round.mcp == state.mcp)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data("{\"version\":1}".utf8)).mcp == MCPSettings())
        // A device that changed nothing here does not undo what another set.
        var remote = WorkspaceState()
        remote.mcp.readFolders = ["X"]
        #expect(WorkspaceState.merged(base: WorkspaceState(), local: WorkspaceState(), remote: remote).mcp.readFolders == ["X"])
        var local = WorkspaceState()
        local.mcp.readFolders = ["Y"]
        #expect(WorkspaceState.merged(base: WorkspaceState(), local: local, remote: remote).mcp.readFolders == ["Y"])
    }
}

/// The HTTP in front of the server: read from bytes as they arrive, and answered by the rules a server behind a tunnel needs.
@Suite struct MCPHTTPTests {
    private func request(_ method: String = "POST", _ path: String = "/mcp", headers: [String] = [], body: String = "") -> Data {
        var lines = ["\(method) \(path) HTTP/1.1", "Host: localhost"] + headers
        if !body.isEmpty { lines.append("Content-Length: \(body.utf8.count)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }

    private func parsed(_ data: Data) -> HTTPRequest? {
        if case .request(let r, _) = HTTPParse.parse(data) { return r }
        return nil
    }

    @Test func aRequestIsReadOnceAllOfItHasArrived() {
        let whole = request(headers: ["Content-Type: application/json", "Authorization: Bearer abc"], body: "{\"a\":1}")
        for cut in [5, 20, whole.count - 8, whole.count - 1] {
            #expect(HTTPParse.parse(whole.prefix(cut)) == .needMore(sendContinue: false), "cut at \(cut)")
        }
        let r = parsed(whole)
        #expect(r?.method == "POST" && r?.path == "/mcp" && r?.body == Data("{\"a\":1}".utf8))
        #expect(r?.headers["authorization"] == "Bearer abc" && r?.headers["content-type"] == "application/json")
        if case .request(_, let consumed) = HTTPParse.parse(whole + Data("GET / HTTP/1.1\r\n".utf8)) { #expect(consumed == whole.count) } else { Issue.record("no request") }
        #expect(parsed(request("POST", "/mcp?x=1", body: "{}"))?.path == "/mcp")
    }

    @Test func aChunkedBodyIsJoinedAndAnAnnouncedOneAsksToContinue() {
        let chunked = Data("POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nwiki\r\n5;ext=1\r\npedia\r\n0\r\n\r\n".utf8)
        #expect(parsed(chunked)?.body == Data("wikipedia".utf8))
        #expect(HTTPParse.parse(chunked.dropLast(3)) == .needMore(sendContinue: false))
        let expecting = Data("POST /mcp HTTP/1.1\r\nContent-Length: 5\r\nExpect: 100-continue\r\n\r\n".utf8)
        #expect(HTTPParse.parse(expecting) == .needMore(sendContinue: true))
    }

    @Test func anythingAmbiguousIsRefusedNotGuessed() {
        func status(_ text: String) -> Int? { if case .invalid(let s, _) = HTTPParse.parse(Data(text.utf8)) { s } else { nil } }
        #expect(status("POST /mcp HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nab") == 400)
        #expect(status("POST /mcp HTTP/1.1\r\nContent-Length: 2\r\nTransfer-Encoding: chunked\r\n\r\n") == 400)   // request smuggling
        #expect(status("POST /mcp HTTP/1.1\r\nTransfer-Encoding: gzip\r\n\r\n") == 400)
        #expect(status("POST /mcp HTTP/1.1\r\nContent-Length: -1\r\n\r\n") == 400)
        #expect(status("POST /mcp HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n") == 413)
        #expect(status("POST mcp HTTP/1.1\r\n\r\n") == 400)
        #expect(status("POST /mcp HTTP/2\r\n\r\n") == 400)
        #expect(status("POST /mcp HTTP/1.1\r\nNoColon\r\n\r\n") == 400)
        #expect(status("POST /mcp HTTP/1.1\r\n folded: x\r\n\r\n") == 400)
        #expect(status("POST /mcp HTTP/1.1\r\nAuthorization: a\r\nAuthorization: b\r\n\r\n") == 400)
        #expect(HTTPParse.parse(Data(repeating: 65, count: 20_000)) == .invalid(status: 431, reason: "The headers are too long."))
    }

    private func router() -> (MCPHTTPRouter, ScratchWorkspace) {
        let workspace = ScratchWorkspace()
        let mcp = MCPWorkspace(root: workspace.root, index: { WorkspaceIndexer.build(root: workspace.root) }, settings: { MCPSettings() }, didWrite: {}, now: { Date() })
        let router = MCPHTTPRouter(server: MCPServer(workspace: mcp, serverVersion: "t"),
                                   authenticate: { header in header == "Bearer noahos_good" ? .granted(MCPPrincipal(label: "Test", scope: .contribute))
                                       : .rejected(reason: header == nil ? MCPAuthResult.noToken : "bad", subject: nil, forbidden: false) })
        return (router, workspace)
    }

    @Test func theEndpointAnswersOnlyAKnownCallerSendingJSONAndNotAWebPage() async {
        let (router, _) = router()
        let rpc = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}"
        let good = ["Authorization: Bearer noahos_good", "Content-Type: application/json"]
        func send(_ method: String = "POST", _ path: String = "/mcp", headers: [String], body: String = rpc) async -> HTTPResponse {
            guard let r = parsed(request(method, path, headers: headers, body: body)) else { return HTTPResponse(status: 0) }
            return await router.respond(to: r)
        }
        let ok = await send(headers: good)
        #expect(ok.status == 200 && ok.headers["Content-Type"] == "application/json")
        #expect(JSONValue.parse(ok.body)?["id"]?.int == 1)
        #expect((await send("POST", "/mcp/", headers: good)).status == 200)
        #expect((await send(headers: ["Content-Type: application/json"])).status == 401)
        #expect((await send(headers: ["Authorization: Bearer noahos_bad", "Content-Type: application/json"])).headers["WWW-Authenticate"] == "Bearer realm=\"NoahOS\"")
        #expect((await send(headers: good + ["Origin: https://evil.example"])).status == 403)   // not even with a good token: a page has no business here
        #expect((await send(headers: ["Authorization: Bearer noahos_good", "Content-Type: text/plain"])).status == 415)
        #expect((await send("GET", "/mcp", headers: good)).status == 405)
        #expect((await send("DELETE", "/mcp", headers: good)).status == 405)
        #expect((await send("POST", "/other", headers: good)).status == 404)
        let note = await send(headers: good, body: "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}")
        #expect(note.status == 202 && note.body.isEmpty)
        let root = await send("GET", "/", headers: [])
        #expect(root.status == 200 && String(decoding: root.body, as: UTF8.self).hasPrefix("NoahOS MCP server"))
    }

    @Test func aResponseSaysItsLengthAndClosesTheConnection() {
        let text = String(decoding: HTTPResponse.json(200, ["a": 1]).serialized(), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: 7\r\n") && text.contains("Connection: close\r\n") && text.hasSuffix("\r\n\r\n{\"a\":1}"))
    }
}

/// Signing in with a provider's tokens: a real RSA key signs them, a fake provider publishes it, and the checks that matter are tried one by
/// one (a token for another server, an expired one, a forged one, one that names no algorithm, and someone nobody allowed).
@Suite struct MCPOAuthTests {
    final class Signer: @unchecked Sendable {
        let kid: String
        let privateKey: SecKey
        let n: Data, e: Data
        init(kid: String = "key-1") {
            self.kid = kid
            let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
            privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, nil)!
            let der = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(privateKey)!, nil)! as Data
            // PKCS #1: SEQUENCE { INTEGER n, INTEGER e }
            var i = 1
            func readLength() -> Int { let b = Int(der[i]); i += 1; if b < 0x80 { return b }; let count = b & 0x7F; var v = 0; for _ in 0..<count { v = v << 8 | Int(der[i]); i += 1 }; return v }
            _ = readLength()
            func readInteger() -> Data { i += 1; let len = readLength(); let bytes = der[i..<i + len]; i += len; return Data(bytes.drop(while: { $0 == 0 })) }
            n = readInteger(); e = readInteger()
        }

        private static func b64(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }

        var jwks: Data { JSONValue.object(["keys": [["kty": "RSA", "kid": .string(kid), "use": "sig", "alg": "RS256", "n": .string(Self.b64(n)), "e": .string(Self.b64(e))]]]).data() }

        func token(_ claims: [String: JSONValue], alg: String = "RS256", kid: String? = nil, sign: Bool = true) -> String {
            let header = Self.b64(JSONValue.object(["alg": .string(alg), "typ": "JWT", "kid": .string(kid ?? self.kid)]).data())
            let payload = Self.b64(JSONValue.object(claims).data())
            let signed = Data("\(header).\(payload)".utf8)
            guard sign else { return "\(header).\(payload)." }
            let signature = SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, nil)! as Data
            return "\(header).\(payload).\(Self.b64(signature))"
        }
    }

    static let issuer = "https://provider.example"
    static let resource = "https://noahos.example/mcp"
    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    final class Provider: @unchecked Sendable {
        private let lock = NSLock()
        var jwks: Data
        var issuerInDocument = MCPOAuthTests.issuer
        private var _fetches: [String] = []
        var fetches: [String] { lock.withLock { _fetches } }
        init(_ signer: Signer) { jwks = signer.jwks }
        func fetch(_ url: URL) async throws -> Data {
            lock.withLock { _fetches.append(url.path) }
            switch url.path {
            case "/.well-known/oauth-authorization-server": return JSONValue.object(["issuer": .string(issuerInDocument), "jwks_uri": .string("\(MCPOAuthTests.issuer)/jwks")]).data()
            case "/jwks": return jwks
            default: throw URLError(.fileDoesNotExist)
            }
        }
    }

    private func claims(sub: String = "user_noah", iss: String = issuer, aud: JSONValue = .string(resource), exp: Double = now.timeIntervalSince1970 + 300, extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        var c: [String: JSONValue] = ["iss": .string(iss), "sub": .string(sub), "aud": aud, "exp": .double(exp), "client_id": "https://chatgpt.com/oauth/client.json"]
        for (k, v) in extra { c[k] = v }
        return c
    }

    private func authenticator(_ signer: Signer, provider: Provider? = nil, allowed: [String] = ["user_noah"], scope: MCPScope = .contribute) -> (MCPOAuthAuthenticator, Provider) {
        let provider = provider ?? Provider(signer)
        var settings = MCPOAuthSettings()
        settings.issuer = Self.issuer + "/"   // a slash at the end is the same provider
        settings.allowedSubjects = allowed
        settings.scope = scope
        let auth = MCPOAuthAuthenticator(settings: { settings }, audiences: { [Self.resource] }, fetch: { try await provider.fetch($0) }, now: { Self.now })
        return (auth, provider)
    }

    private func reason(_ result: MCPAuthResult) -> String? { if case .rejected(let r, _, _) = result { r } else { nil } }

    @Test func aGoodTokenFromAnAllowedPersonIsLetIn() async {
        let signer = Signer()
        let (auth, _) = authenticator(signer, scope: .read)
        let result = await auth.authenticate(signer.token(claims()))
        #expect(result == .granted(MCPPrincipal(label: "ChatGPT", scope: .read)))
        // The audience may be named in a list.
        #expect(await auth.authenticate(signer.token(claims(aud: ["other", .string(Self.resource)]))) == .granted(MCPPrincipal(label: "ChatGPT", scope: .read)))
    }

    @Test func aGoodTokenFromSomeoneNobodyAllowedIsForbiddenAndNamed() async {
        let signer = Signer()
        let (auth, _) = authenticator(signer, allowed: [])
        guard case .rejected(let why, let subject, let forbidden) = await auth.authenticate(signer.token(claims(sub: "user_stranger"))) else { Issue.record("let in"); return }
        #expect(forbidden && subject == "user_stranger" && why.contains("user_stranger"))
        let (other, _) = authenticator(signer, allowed: ["user_noah"])
        guard case .rejected(_, _, let again) = await other.authenticate(signer.token(claims(sub: "user_stranger"))) else { Issue.record("let in"); return }
        #expect(again)
    }

    @Test func aTokenThatIsNotForThisServerFromThisProviderOrInTimeIsNotTaken() async {
        let signer = Signer()
        let (auth, _) = authenticator(signer)
        let wrongAudience = await auth.authenticate(signer.token(claims(aud: "https://another.example/mcp")))
        let wrongIssuer = await auth.authenticate(signer.token(claims(iss: "https://evil.example")))
        let expired = await auth.authenticate(signer.token(claims(exp: Self.now.timeIntervalSince1970 - 3600)))
        let noSubject = await auth.authenticate(signer.token(claims(extra: ["sub": ""])))
        let future = await auth.authenticate(signer.token(claims(extra: ["nbf": .double(Self.now.timeIntervalSince1970 + 3600)])))
        for (result, word) in [(wrongAudience, "audience"), (wrongIssuer, "evil.example"), (expired, "expired"), (noSubject, "no one"), (future, "not valid yet")] {
            guard case .rejected(let why, _, let forbidden) = result else { Issue.record("\(word) was let in"); continue }
            #expect(why.contains(word) && !forbidden, "\(word): \(why)")
        }
        // A little clock difference is allowed, not a lot.
        #expect(await auth.authenticate(signer.token(claims(exp: Self.now.timeIntervalSince1970 - 30))) == .granted(MCPPrincipal(label: "ChatGPT", scope: .contribute)))
    }

    @Test func aForgedTokenIsNotTaken() async {
        let signer = Signer(), forger = Signer()
        let (auth, _) = authenticator(signer)
        let good = signer.token(claims())
        let parts = good.split(separator: ".").map(String.init)
        let tamperedClaims = claims(sub: "user_stranger")
        let tampered = parts[0] + "." + signer.token(tamperedClaims).split(separator: ".")[1] + "." + parts[2]   // another payload under the real signature
        let cases: [(String, String)] = [
            ("signed by another key", forger.token(claims())),
            ("payload changed", tampered),
            ("alg none", signer.token(claims(), alg: "none", sign: false)),
            ("alg HS256", signer.token(claims(), alg: "HS256")),
            ("not a token", "abc.def"),
            ("no signature", parts[0] + "." + parts[1] + "."),
        ]
        for (name, token) in cases {
            guard case .rejected(_, _, let forbidden) = await auth.authenticate(token) else { Issue.record("\(name) was let in"); continue }
            #expect(!forbidden, "\(name)")
        }
    }

    @Test func aProviderThatNamesAnotherIssuerIsNotBelieved() async {
        let signer = Signer()
        let provider = Provider(signer)
        provider.issuerInDocument = "https://evil.example"
        let (auth, _) = authenticator(signer, provider: provider)
        #expect(reason(await auth.authenticate(signer.token(claims())))?.contains("could not be read") == true)
    }

    @Test func keysAreKeptAndAskedForAgainWhenATokenNamesOneNotHeld() async {
        let first = Signer(kid: "key-1"), second = Signer(kid: "key-2")
        let provider = Provider(first)
        let clock = Box(Self.now)
        var settings = MCPOAuthSettings()
        settings.issuer = Self.issuer
        settings.allowedSubjects = ["user_noah"]
        let auth = MCPOAuthAuthenticator(settings: { settings }, audiences: { [Self.resource] }, fetch: { try await provider.fetch($0) }, now: { clock.value })
        let granted = MCPAuthResult.granted(MCPPrincipal(label: "ChatGPT", scope: .contribute))
        #expect(await auth.authenticate(first.token(claims())) == granted)
        #expect(await auth.authenticate(first.token(claims())) == granted)
        #expect(provider.fetches.filter { $0 == "/jwks" }.count == 1)   // held, not asked for each time
        // The provider rotates its keys. Asked again only once a minute, so a stranger cannot make this Mac fetch over and over:
        provider.jwks = second.jwks
        #expect(await auth.authenticate(second.token(claims())) != granted)
        #expect(provider.fetches.filter { $0 == "/jwks" }.count == 1)
        clock.update { $0 = $0.addingTimeInterval(120) }
        #expect(await auth.authenticate(second.token(claims())) == granted)
        #expect(provider.fetches.filter { $0 == "/jwks" }.count == 2)
    }

    @Test func theHeaderIsReadInOnePlaceAndOnlyABearerTokenIsLookedAt() async {
        let signer = Signer()
        let (auth, provider) = authenticator(signer)
        #expect(await auth.authenticate(header: "Bearer \(signer.token(claims()))") == .granted(MCPPrincipal(label: "ChatGPT", scope: .contribute)))
        #expect(await auth.authenticate(header: "bearer \(signer.token(claims()))") == .granted(MCPPrincipal(label: "ChatGPT", scope: .contribute)))
        #expect(reason(await auth.authenticate(header: nil)) == MCPAuthResult.noToken)
        #expect(reason(await auth.authenticate(header: "")) == MCPAuthResult.noToken)
        let fetched = provider.fetches.count
        for header in ["Bearer", "Basic abc", signer.token(claims())] { #expect(reason(await auth.authenticate(header: header)) != nil, "\(header)") }
        #expect(provider.fetches.count == fetched)   // nothing that is not a bearer token is taken to the provider
    }

    @Test func theIssuerMustBeAnHTTPSAddress() {
        #expect(MCPOAuth.normalized(" https://a.authkit.app/ ") == "https://a.authkit.app")
        #expect(MCPOAuth.normalized("http://127.0.0.1:9000") == "http://127.0.0.1:9000")
        for bad in ["", "http://a.example", "ftp://a.example", "a.example", "https://a.example?x=1", "https://", "javascript:alert(1)"] { #expect(MCPOAuth.normalized(bad) == nil, "\(bad)") }
        #expect(MCPOAuth.label(forClient: "https://chatgpt.com/oauth/client.json") == "ChatGPT")
        #expect(MCPOAuth.label(forClient: "https://claude.ai/oauth/x") == "Claude")
        #expect(MCPOAuth.label(forClient: nil) == "OAuth client")
    }

    @Test func theRouterTellsAClientWhereToSignInAndRefusesTheOneNobodyAllowed() async {
        let workspace = ScratchWorkspace()
        let mcp = MCPWorkspace(root: workspace.root, index: { WorkspaceIndexer.build(root: workspace.root) }, settings: { MCPSettings() }, didWrite: {}, now: { Date() })
        let info = MCPHTTPRouter.Resource(resource: Self.resource, issuer: Self.issuer)
        let refusals = Box<[String]>([])
        func router(_ result: MCPAuthResult, published: Bool = true) -> MCPHTTPRouter {
            MCPHTTPRouter(server: MCPServer(workspace: mcp, serverVersion: "t"), authenticate: { _ in result }, resource: { published ? info : nil }, onRefusal: { why, subject in refusals.update { $0.append("\(why)|\(subject ?? "")") } })
        }
        func post(_ r: MCPHTTPRouter) async -> HTTPResponse {
            await r.respond(to: HTTPRequest(method: "POST", path: "/mcp", headers: ["content-type": "application/json", "authorization": "Bearer x"], body: Data("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}".utf8)))
        }
        let unauthorized = await post(router(.rejected(reason: "the token has expired", subject: nil, forbidden: false)))
        #expect(unauthorized.status == 401)
        #expect(unauthorized.headers["WWW-Authenticate"] == "Bearer realm=\"NoahOS\", resource_metadata=\"https://noahos.example/.well-known/oauth-protected-resource/mcp\"")
        #expect((await post(router(.rejected(reason: "r", subject: nil, forbidden: false), published: false))).headers["WWW-Authenticate"] == "Bearer realm=\"NoahOS\"")
        #expect((await post(router(.rejected(reason: "not allowed", subject: "user_x", forbidden: true)))).status == 403)
        #expect(refusals.value.contains("not allowed|user_x"))
        #expect((await post(router(.granted(MCPPrincipal(label: "ChatGPT", scope: .read))))).status == 200)
        // A first request with no token is how a client finds out where to sign in: it is not a refusal to show.
        let before = refusals.value.count
        _ = await post(router(.rejected(reason: "no token", subject: nil, forbidden: false)))
        #expect(refusals.value.count == before)

        for path in ["/.well-known/oauth-protected-resource", "/.well-known/oauth-protected-resource/mcp"] {
            let meta = await router(.granted(MCPPrincipal(label: "x", scope: .read))).respond(to: HTTPRequest(method: "GET", path: path, headers: [:], body: Data()))
            let json = JSONValue.parse(meta.body)
            #expect(meta.status == 200 && json?["resource"]?.string == Self.resource && json?["authorization_servers"]?.array?.compactMap(\.string) == [Self.issuer], "\(path)")
        }
        let none = await router(.rejected(reason: "r", subject: nil, forbidden: false), published: false).respond(to: HTTPRequest(method: "GET", path: "/.well-known/oauth-protected-resource", headers: [:], body: Data()))
        #expect(none.status == 404)
    }

    final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: T
        init(_ value: T) { _value = value }
        var value: T { lock.withLock { _value } }
        func update(_ change: (inout T) -> Void) { lock.withLock { change(&_value) } }
    }
}
