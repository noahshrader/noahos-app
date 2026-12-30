import Foundation

/// What the tools work on: the workspace, as the app sees it now. The host (the Mac app) supplies the closures, so Core never reaches for the
/// app's state, and tests supply a folder.
nonisolated struct MCPWorkspace: Sendable {
    let root: URL
    /// The index as it is now (a value: it does not change under a tool).
    let index: @Sendable () async -> WorkspaceIndex
    let settings: @Sendable () async -> MCPSettings
    /// Told after a note was written, so the app reads the workspace again and shows it.
    let didWrite: @Sendable () async -> Void
    let now: @Sendable () -> Date
}

/// What happened, for the log (`MCPLog`): a tool called, a connection made, a request refused.
nonisolated struct MCPEvent: Equatable, Sendable {
    let date: Date
    let connection: String
    let tool: String
    let summary: String
    let isError: Bool
}

nonisolated struct MCPToolDefinition: Sendable {
    let name: String
    let title: String
    let description: String
    let inputSchema: JSONValue
    /// A tool that changes nothing (`readOnlyHint`). The others only ever add: there is no tool that deletes, moves or overwrites.
    let readOnly: Bool

    var json: JSONValue {
        ["name": .string(name), "title": .string(title), "description": .string(description), "inputSchema": inputSchema,
         "annotations": ["title": .string(title), "readOnlyHint": .bool(readOnly), "destructiveHint": false, "idempotentHint": .bool(true), "openWorldHint": false]]
    }
}

/// A tool's answer: a value for the model to read, or why it could not.
nonisolated struct MCPToolResult: Error, Sendable {
    var value: JSONValue
    var isError = false
    /// One line for the log.
    var summary: String
    /// A note was made or changed, so the app should read the workspace again.
    var wroteNote = false

    static func failure(_ message: String) -> MCPToolResult { MCPToolResult(value: ["error": .string(message)], isError: true, summary: message) }
}

nonisolated enum MCPKind {
    static let all = ["observation", "recommendation", "decision", "fact", "learning", "obstacle", "next_step"]
    static let reservedKeys: Set<String> = ["source", "kind", "contributed", "updated", "contribution_id", "connection"]
}

/// The tools. A tool sees only what `MCPPolicy` permits, reads notes from their files as they are now, and writes only through the code
/// the editor writes through (`NoteWriter`, `WorkspaceOperations`), so a write never overwrites what it has not seen.
actor MCPToolbox {
    let workspace: MCPWorkspace

    init(workspace: MCPWorkspace) { self.workspace = workspace }

    // MARK: Definitions

    private static func schema(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        ["type": "object", "properties": .object(properties), "required": .array(required.map(JSONValue.string)), "additionalProperties": false]
    }

    nonisolated static let readTools: [MCPToolDefinition] = [
        MCPToolDefinition(
            name: "get_instructions", title: "Get NoahOS instructions",
            description: "How to work with NoahOS: the person's own principles for what to read, what to contribute and how. Call this first in any conversation that will read from or add to NoahOS. With a topic, returns the instructions for that workflow (the topics are listed in the answer and in get_context).",
            inputSchema: schema(["topic": ["type": "string", "description": "A workflow, as listed in `topics` (for example \"Goals review\"). Leave out for the general instructions."]]),
            readOnly: true),
        MCPToolDefinition(
            name: "get_context", title: "Get NoahOS context",
            description: "Where things stand: today's date, what you may read and write, the instruction topics and what was contributed lately. Call this at the start, after get_instructions.",
            inputSchema: schema([:]), readOnly: true),
        MCPToolDefinition(
            name: "search_notes", title: "Search notes",
            description: "Searches the notes you may read, by title and text: every word must match. Returns each note's path, title, date and the text around the match. Search before you create anything, to avoid repeating what is there.",
            inputSchema: schema([
                "query": ["type": "string", "description": "Words to find. All must match."],
                "folder": ["type": "string", "description": "Only notes in this folder and below."],
                "limit": ["type": "integer", "description": "How many to return, 1 to 25. Default 10."],
            ], required: ["query"]),
            readOnly: true),
        MCPToolDefinition(
            name: "list_notes", title: "List notes",
            description: "With no folder, lists the folders you may read and how many notes each holds. With a folder, lists its notes (and the notes below it), newest first.",
            inputSchema: schema([
                "folder": ["type": "string", "description": "A folder from the list of folders."],
                "limit": ["type": "integer", "description": "How many to return, 1 to 100. Default 50."],
                "offset": ["type": "integer", "description": "How many to skip, to see more."],
            ]),
            readOnly: true),
        MCPToolDefinition(
            name: "read_note", title: "Read a note",
            description: "Reads a note: its text as written (with its properties), when it changed, a version to pass back when appending, and the notes that link to it.",
            inputSchema: schema([
                "path": ["type": "string", "description": "The note's path, as search_notes and list_notes give it."],
                "max_chars": ["type": "integer", "description": "Where to cut a long note. Default 40000."],
            ], required: ["path"]),
            readOnly: true),
    ]

    nonisolated static let writeTools: [MCPToolDefinition] = [
        MCPToolDefinition(
            name: "create_note", title: "Create a note",
            description: "Adds a new note to the person's inbox, with where it came from. Use this for anything you contribute unless the person asked you to put it in a particular place (then pass `folder`, which must be one you may write in). It never changes an existing note. Give a `contribution_id` that stays the same for the same contribution (a scheduled review of one week always uses the same id), so that doing it twice adds nothing twice. If the same contribution was already made, the answer says so and nothing is written.",
            inputSchema: schema([
                "title": ["type": "string", "description": "The note's name. Short and specific."],
                "content": ["type": "string", "description": "The note's text, in Markdown. Do not repeat the title as a heading."],
                "source": ["type": "string", "description": "Which AI tool you are, for example \"ChatGPT\" or \"Claude\"."],
                "kind": ["type": "string", "enum": .array(MCPKind.all.map(JSONValue.string)), "description": "What this is: an observation (what you saw), a recommendation (what you suggest), a decision (what the person decided), a fact (established, say how you know), a learning, an obstacle or a next step."],
                "contribution_id": ["type": "string", "description": "A stable key for this contribution, for example \"goals-review/2026-W51\"."],
                "related": ["type": "array", "items": ["type": "string"], "description": "Notes this relates to, by path or name: they are linked from the note."],
                "properties": ["type": "object", "additionalProperties": ["type": "string"], "description": "More properties for the note's header, such as {\"goal\": \"Health\"}."],
                "folder": ["type": "string", "description": "Only if the person asked you to put the note in a particular folder."],
                "on_duplicate": ["type": "string", "enum": ["skip", "update"], "description": "If this contribution_id was used before: `skip` (default) leaves the note; `update` replaces your own text in it, unless the person has edited it."],
            ], required: ["title", "content", "source"]),
            readOnly: false),
        MCPToolDefinition(
            name: "append_to_note", title: "Add to a note",
            description: "Adds a dated section at the end of an existing note. Only for notes you may write in, and only when the person asked you to add to a note: otherwise use create_note. It never changes what is already in the note. Give a `contribution_id` to make repeating it harmless.",
            inputSchema: schema([
                "path": ["type": "string", "description": "The note's path."],
                "content": ["type": "string", "description": "What to add, in Markdown."],
                "source": ["type": "string", "description": "Which AI tool you are."],
                "kind": ["type": "string", "enum": .array(MCPKind.all.map(JSONValue.string)), "description": "What this is, as for create_note."],
                "contribution_id": ["type": "string", "description": "A stable key for this contribution."],
                "expected_version": ["type": "string", "description": "The version read_note gave, to be sure the note has not changed since you read it."],
            ], required: ["path", "content", "source"]),
            readOnly: false),
    ]

    nonisolated static func tools(for scope: MCPScope) -> [MCPToolDefinition] { scope == .contribute ? readTools + writeTools : readTools }

    // MARK: Calling

    func call(_ name: String, _ arguments: JSONValue, as principal: MCPPrincipal) async -> MCPToolResult {
        let index = await workspace.index(), settings = await workspace.settings()
        let policy = MCPPolicy(settings)
        let isWrite = Self.writeTools.contains { $0.name == name }
        guard Self.tools(for: principal.scope).contains(where: { $0.name == name }) else {
            return .failure(isWrite ? "This connection can read but not contribute." : "There is no tool called “\(name)”.")
        }
        let result: MCPToolResult
        switch name {
        case "get_instructions": result = getInstructions(arguments, index: index, settings: settings)
        case "get_context": result = getContext(index: index, settings: settings, policy: policy, principal: principal)
        case "search_notes": result = searchNotes(arguments, index: index, policy: policy)
        case "list_notes": result = listNotes(arguments, index: index, policy: policy)
        case "read_note": result = readNote(arguments, index: index, policy: policy)
        case "create_note": result = createNote(arguments, index: index, policy: policy, principal: principal)
        case "append_to_note": result = appendToNote(arguments, index: index, policy: policy, principal: principal)
        default: return .failure("There is no tool called “\(name)”.")
        }
        if result.wroteNote { await workspace.didWrite() }
        return result
    }

    // MARK: Reading

    private func getInstructions(_ args: JSONValue, index: WorkspaceIndex, settings: MCPSettings) -> MCPToolResult {
        let topics = MCPInstructions.topics(in: index, folder: settings.instructionsFolder)
        if let name = args["topic"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            guard let found = MCPInstructions.topic(name, in: index, folder: settings.instructionsFolder, root: workspace.root) else {
                return .failure("There are no instructions for “\(name)”. The topics are: \(topics.map(\.title).joined(separator: ", ")).")
            }
            return MCPToolResult(value: ["topic": .string(found.title), "instructions": .string(found.text)], summary: "instructions: \(found.title)")
        }
        let general = MCPInstructions.general(in: index, folder: settings.instructionsFolder, root: workspace.root)
        return MCPToolResult(value: ["instructions": .string(general), "topics": .array(topics.map { .string($0.title) })], summary: "instructions")
    }

    private func getContext(index: WorkspaceIndex, settings: MCPSettings, policy: MCPPolicy, principal: MCPPrincipal) -> MCPToolResult {
        let recent = ((try? MCPLedgerFile.load(in: workspace.root)) ?? MCPLedger()).entries
            .filter { $0.value.tool == "create_note" }.sorted { $0.value.at > $1.value.at }.prefix(10)
            .map { JSONValue.object(["path": .string($0.value.path), "source": .string($0.value.source), "at": .string(Self.timestamp($0.value.at))]) }
        let topics = MCPInstructions.topics(in: index, folder: settings.instructionsFolder).map { JSONValue.string($0.title) }
        let value: JSONValue = [
            "now": .string(Self.timestamp(workspace.now())),
            "weekday": .string(Self.weekday(workspace.now())),
            "connection": .string(principal.label),
            "can_contribute": .bool(principal.scope == .contribute),
            "read_everything": .bool(policy.readsEverything),
            "write_everything": .bool(policy.writesEverything),
            "readable_folders": .array(Self.readableList(policy, index).map(JSONValue.string)),
            "writable_folders": .array((policy.writesEverything ? Self.topFolders(index) : policy.writableFolders).map(JSONValue.string)),
            "inbox": .string(policy.inbox),
            "instruction_topics": .array(topics),
            "recent_contributions": .array(Array(recent)),
        ]
        return MCPToolResult(value: value, summary: "context")
    }

    /// The folders to offer a provider: those chosen, or with everything open the workspace's top-level folders.
    private static func readableList(_ policy: MCPPolicy, _ index: WorkspaceIndex) -> [String] {
        policy.readsEverything ? topFolders(index) : policy.readableFolders
    }

    private static func topFolders(_ index: WorkspaceIndex) -> [String] { index.folders.map(\.id).sorted() }

    private func searchNotes(_ args: JSONValue, index: WorkspaceIndex, policy: MCPPolicy) -> MCPToolResult {
        guard let query = args["query"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else { return .failure("`query` is needed.") }
        let limit = min(max(args["limit"]?.int ?? 10, 1), 25)
        var folder: String?
        if let raw = args["folder"]?.string, !raw.isEmpty {
            guard let valid = MCPPolicy.validFolder(raw), policy.canRead(folder: valid) else { return .failure("“\(raw)” is not a folder you may read.") }
            folder = valid
        }
        var found: [JSONValue] = []
        for hit in NoteSearch.search(query, in: index) {
            guard let note = index.notesByID[hit.id], policy.canRead(noteID: note.id), folder.map({ MCPPolicy.isWithin(note.folder, folder: $0) }) ?? true else { continue }
            var item: [String: JSONValue] = ["path": .string(note.id), "title": .string(note.title), "modified": .string(Self.timestamp(note.modified))]
            if let snippet = hit.snippet { item["snippet"] = .string(snippet) }
            found.append(.object(item))
            if found.count == limit { break }
        }
        return MCPToolResult(value: ["results": .array(found), "count": .int(found.count)], summary: "search “\(query)”: \(found.count)")
    }

    private func listNotes(_ args: JSONValue, index: WorkspaceIndex, policy: MCPPolicy) -> MCPToolResult {
        guard let raw = args["folder"]?.string, !raw.isEmpty else {
            let folders = Self.readableList(policy, index).map { folder -> JSONValue in
                ["path": .string(folder), "notes": .int(index.notes.filter { MCPPolicy.isWithin($0.folder, folder: folder) }.count)]
            }
            return MCPToolResult(value: ["folders": .array(folders)], summary: "list folders")
        }
        guard let folder = MCPPolicy.validFolder(raw), policy.canRead(folder: folder) else { return .failure("“\(raw)” is not a folder you may read.") }
        let limit = min(max(args["limit"]?.int ?? 50, 1), 100), offset = max(args["offset"]?.int ?? 0, 0)
        let all = index.notes.filter { MCPPolicy.isWithin($0.folder, folder: folder) }.sorted { $0.modified > $1.modified }
        let page = all.dropFirst(offset).prefix(limit).map { note -> JSONValue in
            ["path": .string(note.id), "title": .string(note.title), "modified": .string(Self.timestamp(note.modified))]
        }
        return MCPToolResult(value: ["notes": .array(Array(page)), "total": .int(all.count), "offset": .int(offset)], summary: "list \(folder): \(page.count)")
    }

    private func readNote(_ args: JSONValue, index: WorkspaceIndex, policy: MCPPolicy) -> MCPToolResult {
        guard let path = args["path"]?.string, !path.isEmpty else { return .failure("`path` is needed.") }
        guard let id = Self.resolve(path, in: index), policy.canRead(noteID: id) else { return .failure("There is no note “\(path)” that you may read.") }
        guard let (data, state) = NoteWriter.read(workspace.root.appendingPathComponent(id)) else { return .failure("“\(path)” could not be read.") }
        let limit = min(max(args["max_chars"]?.int ?? 40_000, 500), 100_000)
        let (text, cut) = Self.cut(NoteContent.decode(data).text, to: limit)
        let linking = (index.backlinks[id] ?? []).filter(policy.canRead(noteID:))
        // The text is `text`, not `content`: ChatGPT reads a top-level `content` of a tool's JSON as its own wrapper and shows `{}` (the cloud copy says the same).
        let value: JSONValue = [
            "path": .string(id), "title": .string(index.notesByID[id]?.title ?? ""), "modified": .string(Self.timestamp(index.notesByID[id]?.modified ?? workspace.now())),
            "version": .string(state.sha256), "text": .string(text), "truncated": .bool(cut), "linked_from": .array(linking.map(JSONValue.string)),
        ]
        return MCPToolResult(value: value, summary: "read \(id)")
    }

    // MARK: Writing

    nonisolated struct Contribution {
        let source: String
        let kind: String?
        let key: String?
        let content: String
    }

    /// The fields both write tools share, checked.
    private func contribution(_ args: JSONValue) -> Result<Contribution, MCPToolResult> {
        guard let content = args["content"]?.string, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.failure("`content` is needed.")) }
        guard content.count <= 100_000 else { return .failure(.failure("`content` is too long (100,000 characters at most).")) }
        guard let source = args["source"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty, source.count <= 60, !source.contains("\n") else {
            return .failure(.failure("`source` is needed: the name of the AI tool you are, such as “ChatGPT” or “Claude”."))
        }
        var kind: String?
        if let raw = args["kind"]?.string, !raw.isEmpty {
            guard MCPKind.all.contains(raw) else { return .failure(.failure("`kind` must be one of \(MCPKind.all.joined(separator: ", ")).")) }
            kind = raw
        }
        var key: String?
        if let raw = args["contribution_id"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            guard raw.count <= 200, !raw.contains("\n") else { return .failure(.failure("`contribution_id` is too long or has more than one line.")) }
            key = raw
        }
        return .success(Contribution(source: source, kind: kind, key: key, content: content))
    }

    private func createNote(_ args: JSONValue, index: WorkspaceIndex, policy: MCPPolicy, principal: MCPPrincipal) -> MCPToolResult {
        let c: Contribution
        switch contribution(args) { case .success(let v): c = v; case .failure(let r): return r }
        let title: String
        do { title = try WorkspaceOperations.validNoteName(args["title"]?.string ?? "") } catch { return .failure("`title` is not a name a note can have: \(error.localizedDescription)") }
        let requested = args["folder"]?.string
        guard let folder = policy.writableFolder(requested, existing: Set(index.notes.map(\.folder)).sorted()) else { return .failure("“\(requested ?? "")” is not a folder you may write in. Leave `folder` out to use the inbox.") }
        guard Self.staysInWorkspace(folder: folder, root: workspace.root) else { return .failure("That folder is not inside the workspace.") }
        let onDuplicate = args["on_duplicate"]?.string ?? "skip"
        guard ["skip", "update"].contains(onDuplicate) else { return .failure("`on_duplicate` must be `skip` or `update`.") }

        var extra: [(key: String, value: String)] = []
        if let given = args["properties"]?.object {
            guard given.count <= 10 else { return .failure("`properties` can have 10 entries at most.") }
            for (key, value) in given.sorted(by: { $0.key < $1.key }) {
                guard key.range(of: #"^[A-Za-z][A-Za-z0-9_-]{0,39}$"#, options: .regularExpression) != nil, !MCPKind.reservedKeys.contains(key.lowercased()) else {
                    return .failure("“\(key)” can’t be a property name here.")
                }
                guard let text = value.string, text.count <= 500 else { return .failure("The property “\(key)” must be text of 500 characters or less.") }
                extra.append((key, text.replacingOccurrences(of: "\n", with: " ")))
            }
        }
        var links: [String] = [], unresolved: [String] = []
        for raw in args["related"]?.array?.compactMap(\.string).prefix(20) ?? [] {
            var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if target.hasPrefix("[["), target.hasSuffix("]]") { target = String(target.dropFirst(2).dropLast(2)) }
            if let id = Self.resolve(target, in: index), policy.canRead(noteID: id) { links.append(Self.link(to: id, in: index)) } else { unresolved.append(raw) }
        }

        // From here to the ledger's write nothing waits, so two calls cannot both find the contribution missing and both write it.
        let digest = DiskState.hash(Data((title + "\n" + c.content).utf8))
        let key = c.key ?? "content:" + digest
        let ledger: MCPLedger
        do { ledger = try MCPLedgerFile.load(in: workspace.root) } catch { return .failure("The record of earlier contributions can’t be read, so nothing was written (so that nothing is written twice).") }
        if let earlier = ledger.entries[key] {
            return duplicate(of: earlier, key: key, replacing: onDuplicate == "update" && c.key != nil, contribution: c, extra: extra, links: links, principal: principal)
        }

        let text = Self.noteText(contribution: c, connection: principal.label, links: links, extra: extra, now: workspace.now(), updated: nil, key: c.key)
        let id: String
        do { id = try WorkspaceOperations.createNote(titled: title, inFolder: folder, root: workspace.root, contents: Data(text.utf8)) }
        catch { return .failure(error.localizedDescription) }
        let sha = Self.bodyHash(text)
        do { try MCPLedgerFile.update(in: workspace.root) { $0.record(key, .init(path: id, sha: sha, at: workspace.now(), source: c.source, tool: "create_note")) } }
        catch { /* The note is made. If only its record could not be written (the disk is full), a repeat of this call would make it again. */ }

        let madeTitle = NotePath.title(of: id)
        let nameIsFree = (index.noteIDsByName[PathKey.normalize(madeTitle)] ?? []).isEmpty   // the index does not have the new note yet
        var value: [String: JSONValue] = ["status": "created", "path": .string(id), "link": .string(nameIsFree ? "[[\(madeTitle)]]" : "[[\(NotePath.withoutSuffix(id))]]"), "version": .string(DiskState.hash(Data(text.utf8)))]
        let similar = index.notes.filter { policy.canRead(noteID: $0.id) && PathKey.normalize($0.title) == PathKey.normalize(title) }.map { JSONValue.string($0.id) }
        if !similar.isEmpty { value["similar_notes"] = .array(similar) }
        if !unresolved.isEmpty { value["unresolved_related"] = .array(unresolved.map(JSONValue.string)) }
        return MCPToolResult(value: .object(value), summary: "created \(id)", wroteNote: true)
    }

    /// The answer to a contribution that was made before: nothing is written, unless it asked to `update` a note of its own that the person has not edited.
    private func duplicate(of earlier: MCPLedger.Entry, key: String, replacing: Bool, contribution c: Contribution, extra: [(key: String, value: String)], links: [String], principal: MCPPrincipal) -> MCPToolResult {
        let file = workspace.root.appendingPathComponent(earlier.path)
        guard FileManager.default.fileExists(atPath: file.path) || FileManager.default.fileExists(atPath: file.deletingLastPathComponent().appendingPathComponent(ICloudFile.stubName(for: file.lastPathComponent)).path) else {
            return MCPToolResult(value: ["status": "duplicate", "path": .string(earlier.path), "note_deleted": true,
                                         "message": "This was contributed before, and the note has since been removed, so it was not made again."], summary: "duplicate (removed) \(earlier.path)")
        }
        guard replacing, earlier.tool == "create_note" else {
            return MCPToolResult(value: ["status": "duplicate", "path": .string(earlier.path), "message": "This was already contributed, so nothing was written."], summary: "duplicate \(earlier.path)")
        }
        guard let (data, state) = NoteWriter.read(file), case .editable(let current) = NoteContent.decode(data), Self.bodyHash(current) == earlier.sha else {
            return MCPToolResult(value: ["status": "duplicate", "path": .string(earlier.path), "edited_by_person": true,
                                         "message": "The note has been edited since it was contributed, so it was left as it is."], summary: "duplicate (edited) \(earlier.path)")
        }
        let text = Self.noteText(contribution: c, connection: principal.label, links: links, extra: extra, now: workspace.now(), updated: workspace.now(), key: c.key, firstContributed: Self.property("contributed", in: current))
        guard text != current else {
            return MCPToolResult(value: ["status": "duplicate", "path": .string(earlier.path), "message": "This was already contributed, so nothing was written."], summary: "duplicate \(earlier.path)")
        }
        do { _ = try NoteWriter.save(Data(text.utf8), to: file, expecting: state.sha256) }
        catch { return .failure("The note changed while it was being updated, so it was left as it is. Try again.") }
        _ = try? MCPLedgerFile.update(in: workspace.root) { $0.record(key, .init(path: earlier.path, sha: Self.bodyHash(text), at: workspace.now(), source: c.source, tool: "create_note")) }
        return MCPToolResult(value: ["status": "updated", "path": .string(earlier.path), "version": .string(DiskState.hash(Data(text.utf8)))], summary: "updated \(earlier.path)", wroteNote: true)
    }

    private func appendToNote(_ args: JSONValue, index: WorkspaceIndex, policy: MCPPolicy, principal: MCPPrincipal) -> MCPToolResult {
        let c: Contribution
        switch contribution(args) { case .success(let v): c = v; case .failure(let r): return r }
        guard let path = args["path"]?.string, !path.isEmpty else { return .failure("`path` is needed.") }
        guard let id = Self.resolve(path, in: index), policy.canRead(noteID: id) else { return .failure("There is no note “\(path)” that you may read.") }
        guard policy.canWrite(noteID: id) else { return .failure("You may not add to “\(id)”. Use create_note to put what you have in the inbox.") }
        let file = workspace.root.appendingPathComponent(id)

        let digest = DiskState.hash(Data((id + "\n" + c.content).utf8))
        let key = c.key ?? "append:" + digest
        let ledger: MCPLedger
        do { ledger = try MCPLedgerFile.load(in: workspace.root) } catch { return .failure("The record of earlier contributions can’t be read, so nothing was written (so that nothing is written twice).") }
        if let earlier = ledger.entries[key] {
            return MCPToolResult(value: ["status": "duplicate", "path": .string(earlier.path), "message": "This was already added, so nothing was written."], summary: "duplicate \(earlier.path)")
        }
        guard let (data, state) = NoteWriter.read(file) else { return .failure("“\(id)” could not be read.") }
        if let expected = args["expected_version"]?.string, !expected.isEmpty, expected != state.sha256 {
            return .failure("The note has changed since you read it. Read it again and decide what to add.")
        }
        guard case .editable(let current) = NoteContent.decode(data) else { return .failure("“\(id)” can’t be edited here, so nothing was added.") }
        if current.contains(c.content.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return MCPToolResult(value: ["status": "duplicate", "path": .string(id), "message": "That text is already in the note, so nothing was added."], summary: "duplicate \(id)")
        }
        let section = Self.section(contribution: c, now: workspace.now())
        let new = current.trimmingCharacters(in: CharacterSet(charactersIn: "\n")) + "\n\n" + section
        do { _ = try NoteWriter.save(Data(new.utf8), to: file, expecting: state.sha256) }
        catch SaveError.conflict { return .failure("The note changed while it was being added to, so it was left as it is. Read it again and try again.") }
        catch { return .failure("The note could not be saved safely, so it was left as it is.") }
        _ = try? MCPLedgerFile.update(in: workspace.root) { $0.record(key, .init(path: id, sha: DiskState.hash(Data(section.utf8)), at: workspace.now(), source: c.source, tool: "append_to_note")) }
        return MCPToolResult(value: ["status": "appended", "path": .string(id), "version": .string(DiskState.hash(Data(new.utf8)))], summary: "appended to \(id)", wroteNote: true)
    }

    // MARK: Text

    /// A contribution as a note: its properties (who, what kind, when, which contribution), the text, and the notes it relates to.
    static func noteText(contribution c: Contribution, connection: String, links: [String], extra: [(key: String, value: String)], now: Date, updated: Date?, key: String?, firstContributed: String? = nil) -> String {
        var lines = ["---", "source: \(NoteProperties.quoted(c.source))"]
        if let kind = c.kind { lines.append("kind: \(kind)") }
        lines.append("contributed: \(firstContributed ?? NoteProperties.written(now, hasTime: true))")
        if let updated { lines.append("updated: \(NoteProperties.written(updated, hasTime: true))") }
        if let key { lines.append("contribution_id: \(NoteProperties.quoted(key))") }
        lines.append("connection: \(NoteProperties.quoted(connection))")
        for (k, v) in extra { lines.append("\(k): \(NoteProperties.quoted(v))") }
        lines.append("---")
        var text = lines.joined(separator: "\n") + "\n\n" + c.content.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        if !links.isEmpty { text += "\n## Related\n\n" + links.map { "- \($0)" }.joined(separator: "\n") + "\n" }
        return text
    }

    /// What is appended to a note: a heading naming who and when, then the text.
    static func section(contribution c: Contribution, now: Date) -> String {
        let label = c.kind.map { $0.replacingOccurrences(of: "_", with: " ").capitalized } ?? "Note"
        return "## \(label) from \(c.source), \(NoteProperties.written(now, hasTime: false))\n\n" + c.content.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// The hash of a note's text under its properties: what the person would have changed by editing the contribution (the properties are
    /// not, since the app makes the person's own edits to them).
    static func bodyHash(_ text: String) -> String {
        DiskState.hash(Data(MCPNoteText.withoutProperties(text).trimmingCharacters(in: .whitespacesAndNewlines).utf8))
    }

    /// The value of a property in a note's header, as written.
    static func property(_ name: String, in text: String) -> String? {
        guard text.hasPrefix("---"), let block = MarkdownBlocks.scan(text).frontmatter else { return nil }
        for line in (text as NSString).substring(with: block).components(separatedBy: "\n") where line.hasPrefix(name + ":") {
            return line.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    // MARK: Helpers

    /// The note a path, or a name, stands for: its path in the workspace, exactly as the index has it.
    static func resolve(_ path: String, in index: WorkspaceIndex) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if index.notesByID[trimmed] != nil { return trimmed }
        if index.notesByID[trimmed + NotePath.suffix] != nil { return trimmed + NotePath.suffix }
        if case .found(let id) = index.resolveNote(trimmed, from: "") { return id }
        return nil
    }

    /// `[[Name]]` if the name is the note's alone, else its path.
    static func link(to id: String, in index: WorkspaceIndex) -> String {
        let title = index.notesByID[id]?.title ?? NotePath.title(of: id)
        return (index.noteIDsByName[PathKey.normalize(title)] ?? []).count == 1 ? "[[\(title)]]" : "[[\(NotePath.withoutSuffix(id))]]"
    }

    /// Whether `folder` is, or would be, inside the workspace once symbolic links are followed (so a link in the workspace cannot lead a write out of it).
    static func staysInWorkspace(folder: String, root: URL) -> Bool {
        let rootPath = root.resolvingSymlinksInPath().path
        var url = root.appendingPathComponent(folder)
        while !FileManager.default.fileExists(atPath: url.path), url.path.count > rootPath.count { url = url.deletingLastPathComponent() }
        let resolved = url.resolvingSymlinksInPath().path
        return resolved == rootPath || resolved.hasPrefix(rootPath + "/")
    }

    static func cut(_ text: String, to limit: Int) -> (String, Bool) {
        text.count > limit ? (String(text.prefix(limit)), true) : (text, false)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func weekday(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }
}

nonisolated extension NoteContent {
    fileprivate var text: String {
        switch self {
        case .editable(let t), .readOnly(let t, _): t
        }
    }
}
