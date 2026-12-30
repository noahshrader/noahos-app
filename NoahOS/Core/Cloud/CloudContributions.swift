import Foundation

/// What the cloud holds for the Mac to add to the workspace: a note an AI tool made, a section it added to one, or the replacement of its own text (`on_duplicate: update`).
nonisolated struct CloudOperation: Codable, Equatable, Sendable {
    var id: String
    var tool: String
    /// `create`, `append` or `replace`.
    var kind: String
    var source: String
    var connection: String
    var path: String
    var title: String?
    var folder: String?
    /// The whole text of a new or replacing note, rendered by the cloud as `MCPToolbox.noteText` renders it.
    var text: String?
    /// What is added at the end of a note.
    var section: String?
    /// The version of the note the AI read, when it said so.
    var expectedSha: String?
    /// The hash of the text under its properties that the earlier contribution wrote: the note must still be that for a replacement to be made.
    var expectBodySha: String?
    var bodySha: String
    var createdAt: String
    var attempts: Int
}

nonisolated struct CloudPendingAnswer: Codable, Equatable, Sendable { var ops: [CloudOperation] }

/// How an operation ended, as the cloud is told.
nonisolated struct CloudAcknowledgement: Codable, Equatable, Sendable {
    var id: String
    /// `applied`, `skipped_edited`, `skipped_duplicate`, `retry` or `failed`.
    var state: String
    var path: String?
    /// The hash of the note's file now, and of the text the AI wrote in it.
    var sha: String?
    var bodySha: String?
    var error: String?
}

/// A contribution Settings lists: waiting, or ended without being applied.
nonisolated struct CloudContributionItem: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var tool: String
    var kind: String
    var source: String
    var status: String
    var path: String
    var title: String?
    var lastError: String?
    var attempts: Int
    var createdAt: String
    var canRetry: Bool
    var canPutInInbox: Bool
}

nonisolated struct CloudContributionList: Codable, Equatable, Sendable {
    var items: [CloudContributionItem]
    var counts: [String: Int]
}

/// Applies the contributions waiting in the cloud to the workspace, and says how each ended. It writes only through the code the editor and the Mac's own MCP write through: a new note is
/// never made over a file, a section is added only if the note is as it was read, a replacement only if the person has not edited the text. It consults the workspace's ledger first, so a crash
/// between writing and acknowledging adds nothing twice, and it checks the workspace's permissions as they are now, so a change made while the Mac was off is honored.
actor CloudContributionApplier {
    struct Input: Sendable {
        var root: URL
        var settings: MCPSettings
        var now: @Sendable () -> Date = { Date() }
    }

    struct Report: Equatable, Sendable {
        var applied = 0
        var skipped = 0
        var retried = 0
        var failed = 0
        var total: Int { applied + skipped + retried + failed }
    }

    enum Outcome: Error, Equatable, Sendable {
        case applied(path: String, sha: String, bodySha: String)
        case skippedEdited(String)
        case skippedDuplicate(String)
        case retry(String)
        case failed(String)
    }

    private let transport: any CloudTransport
    init(transport: any CloudTransport) { self.transport = transport }

    /// How many the last run wrote to the workspace, even if it was then cut short (the cloud stopped answering), so that the workspace is read again before it is copied.
    private(set) var wroteInLastRun = 0

    /// Fetches what is waiting, applies it in order, and acknowledges each. A cloud that cannot be reached stops it; what was not acknowledged is offered again and is safe to apply again.
    func run(_ input: Input) async throws -> Report {
        var report = Report()
        var renamed: [String: String] = [:]
        wroteInLastRun = 0
        for _ in 0..<8 {      // as many rounds as it takes to empty a long queue, and no more
            let (status, data) = try await transport.post("pending", body: Data("{}".utf8))
            guard status == 200 else { throw CloudError(message: CloudSyncEngine.reason(status: status, data: data)) }
            guard let answer = try? JSONDecoder().decode(CloudPendingAnswer.self, from: data) else { throw CloudError(message: "The cloud’s answer was not understood.") }
            if answer.ops.isEmpty { break }
            for var op in answer.ops {
                try Task.checkCancellation()
                // A note the cloud showed under one name and the workspace made under another (a note of that name came from another device meanwhile): what was added to it goes
                // to the note made, never to the other one.
                if op.kind != "create", let made = renamed[op.path] { op.path = made }
                let outcome = Self.apply(op, input)
                if op.kind == "create", case .applied(let path, _, _) = outcome, !op.path.isEmpty, path != op.path { renamed[op.path] = path }
                if case .applied = outcome { wroteInLastRun += 1 }
                try await acknowledge(op, outcome)
                switch outcome {
                case .applied: report.applied += 1
                case .skippedEdited, .skippedDuplicate: report.skipped += 1
                case .retry: report.retried += 1
                case .failed: report.failed += 1
                }
            }
            if answer.ops.count < 25 { break }
        }
        return report
    }

    /// What Settings lists: contributions waiting, and those that ended without being applied.
    func list() async throws -> CloudContributionList {
        let (status, data) = try await transport.post("contributions", body: Data("{}".utf8))
        guard status == 200 else { throw CloudError(message: CloudSyncEngine.reason(status: status, data: data)) }
        guard let answer = try? JSONDecoder().decode(CloudContributionList.self, from: data) else { throw CloudError(message: "The cloud’s answer was not understood.") }
        return answer
    }

    enum Choice: String, Sendable { case retry, dismiss, inbox }

    /// The person's choice for a contribution that was not applied.
    func resolve(_ id: String, _ choice: Choice) async throws {
        let (status, data) = try await transport.post("resolve", body: JSONEncoder().encode(["id": id, "action": choice.rawValue]))
        guard status == 200 else { throw CloudError(message: CloudSyncEngine.reason(status: status, data: data)) }
        if JSONValue.parse(data)?["ok"]?.bool == false { throw CloudError(message: JSONValue.parse(data)?["error"]?.string ?? "That can’t be done now.") }
    }

    private func acknowledge(_ op: CloudOperation, _ outcome: Outcome) async throws {
        var ack = CloudAcknowledgement(id: op.id, state: "")
        switch outcome {
        case .applied(let path, let sha, let bodySha): ack.state = "applied"; ack.path = path; ack.sha = sha; ack.bodySha = bodySha
        case .skippedEdited(let why): ack.state = "skipped_edited"; ack.error = why
        case .skippedDuplicate(let why): ack.state = "skipped_duplicate"; ack.error = why
        case .retry(let why): ack.state = "retry"; ack.error = why
        case .failed(let why): ack.state = "failed"; ack.error = why
        }
        let (status, data) = try await transport.post("ack", body: JSONEncoder().encode(ack))
        guard status == 200 else { throw CloudError(message: CloudSyncEngine.reason(status: status, data: data)) }
    }

    // MARK: Applying one

    static func apply(_ op: CloudOperation, _ input: Input) -> Outcome {
        switch op.kind {
        case "create": create(op, input)
        case "append": append(op, input)
        case "replace": replace(op, input)
        default: .failed("The cloud sent an operation this version of NoahOS does not know (“\(op.kind)”).")
        }
    }

    /// The ledger's entry for this contribution, if the workspace has one: either this operation was applied before (the entry was made after the cloud accepted it) or another contribution had the same id.
    private enum Earlier { case none, unreadable, ours(MCPLedger.Entry), other(MCPLedger.Entry) }

    private static func earlier(_ op: CloudOperation, _ root: URL) -> Earlier {
        guard let ledger = try? MCPLedgerFile.load(in: root) else { return .unreadable }
        guard let entry = ledger.entries[op.id] else { return .none }
        let accepted = created(op) ?? .distantPast
        return entry.at >= accepted.addingTimeInterval(-2) && entry.tool == (op.kind == "append" ? "append_to_note" : "create_note") ? .ours(entry) : .other(entry)   // the ledger keeps whole seconds
    }

    private static func created(_ op: CloudOperation) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: op.createdAt) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: op.createdAt)
    }

    private static func create(_ op: CloudOperation, _ input: Input) -> Outcome {
        guard let title = op.title, let text = op.text else { return .failed("The cloud sent an incomplete note.") }
        switch earlier(op, input.root) {
        case .unreadable: return .retry("The record of earlier contributions can’t be read, so nothing was written (so that nothing is written twice).")
        case .ours(let entry):      // written before, and not acknowledged
            guard let (_, state) = NoteWriter.read(input.root.appendingPathComponent(entry.path)) else { return .skippedDuplicate("The note was made, and has since been removed.") }
            return .applied(path: entry.path, sha: state.sha256, bodySha: entry.sha)
        case .other: return .skippedDuplicate("A contribution with this id is already in the workspace’s record, so nothing was written.")
        case .none: break
        }
        guard let folder = MCPPolicy(input.settings).writableFolder(op.folder), MCPToolbox.staysInWorkspace(folder: folder, root: input.root) else {
            return .failed("“\(op.folder ?? "")” is no longer a folder an AI tool may write in.")
        }
        let bodySha = MCPToolbox.bodyHash(text)
        // Made before, by a run that stopped before the ledger was written: the note with exactly this text is it, and no second one is made.
        if let made = madeBefore(title: title, folder: folder, text: text, root: input.root) {
            _ = try? MCPLedgerFile.update(in: input.root) { $0.record(op.id, .init(path: made, sha: bodySha, at: input.now(), source: op.source, tool: "create_note")) }
            return .applied(path: made, sha: DiskState.hash(Data(text.utf8)), bodySha: bodySha)
        }
        let id: String
        do { id = try WorkspaceOperations.createNote(titled: title, inFolder: folder, root: input.root, contents: Data(text.utf8)) }
        catch OperationError.invalidName(let why) { return .failed("The title is not a name a note can have: \(why)") }
        catch OperationError.alreadyExists { return .failed("“\(title)” already exists in that folder, under too many names to make another.") }
        catch { return .retry(error.localizedDescription) }
        _ = try? MCPLedgerFile.update(in: input.root) { $0.record(op.id, .init(path: id, sha: bodySha, at: input.now(), source: op.source, tool: "create_note")) }
        return .applied(path: id, sha: DiskState.hash(Data(text.utf8)), bodySha: bodySha)
    }

    /// The note `createNote` would have made for this text (“Title”, “Title 2”…) if one of them already holds exactly it.
    private static func madeBefore(title: String, folder: String, text: String, root: URL) -> String? {
        guard let name = try? WorkspaceOperations.validNoteName(title) else { return nil }
        let wanted = Data(text.utf8)
        for n in 1...200 {
            let file = n == 1 ? "\(name).md" : "\(name) \(n).md"
            let id = folder.isEmpty ? file : folder + "/" + file
            guard let (data, _) = NoteWriter.read(root.appendingPathComponent(id)) else { return nil }      // the first free name: nothing was made past it
            if data == wanted { return id }
        }
        return nil
    }

    /// The note at `path` as it is now, or why it cannot be written to.
    private static func readNote(_ path: String, _ root: URL) -> Result<(Data, DiskState, String), Outcome> {
        // The path came from the cloud: a symbolic link in the workspace must not lead the write out of it.
        guard MCPToolbox.staysInWorkspace(folder: path, root: root) else { return .failure(.failed("“\(path)” is not inside the workspace, so nothing was written.")) }
        let file = root.appendingPathComponent(path)
        guard let (data, state) = NoteWriter.read(file) else {
            let stub = file.deletingLastPathComponent().appendingPathComponent(ICloudFile.stubName(for: file.lastPathComponent))
            return .failure(FileManager.default.fileExists(atPath: stub.path) ? .retry("“\(path)” is not downloaded from iCloud yet.") : .failed("“\(path)” is no longer there, so nothing was added."))
        }
        guard case .editable(let current) = NoteContent.decode(data) else { return .failure(.failed("“\(path)” can’t be edited here, so nothing was added.")) }
        return .success((data, state, current))
    }

    private static func append(_ op: CloudOperation, _ input: Input) -> Outcome {
        guard let section = op.section else { return .failed("The cloud sent an incomplete addition.") }
        guard MCPPolicy(input.settings).canWrite(noteID: op.path) else { return .failed("“\(op.path)” is no longer a note an AI tool may add to.") }
        switch earlier(op, input.root) {
        case .unreadable: return .retry("The record of earlier contributions can’t be read, so nothing was written (so that nothing is written twice).")
        case .ours(let entry):
            guard let (_, state) = NoteWriter.read(input.root.appendingPathComponent(entry.path)) else { return .skippedDuplicate("The section was added, and the note has since been removed.") }
            return .applied(path: entry.path, sha: state.sha256, bodySha: entry.sha)
        case .other: return .skippedDuplicate("This was already added, so nothing was written.")
        case .none: break
        }
        let note: (Data, DiskState, String)
        switch readNote(op.path, input.root) { case .success(let v): note = v; case .failure(let o): return o }
        let (_, state, current) = note
        if let expected = op.expectedSha, expected != state.sha256 {
            return .skippedEdited("The note changed after the AI read it, so the section was not added. Retry adds it anyway.")
        }
        if current.contains(section) { return .skippedDuplicate("That text is already in the note, so nothing was added.") }
        let new = current.trimmingCharacters(in: CharacterSet(charactersIn: "\n")) + "\n\n" + section
        let data = Data(new.utf8)
        do { _ = try NoteWriter.save(data, to: input.root.appendingPathComponent(op.path), expecting: state.sha256) }
        catch SaveError.conflict { return .retry("The note changed while the section was being added, so it was left as it is.") }
        catch SaveError.missing { return .failed("“\(op.path)” is no longer there, so nothing was added.") }
        catch { return .retry("The note could not be saved safely, so it was left as it is.") }
        let sectionSha = DiskState.hash(Data(section.utf8))
        _ = try? MCPLedgerFile.update(in: input.root) { $0.record(op.id, .init(path: op.path, sha: sectionSha, at: input.now(), source: op.source, tool: "append_to_note")) }
        return .applied(path: op.path, sha: DiskState.hash(data), bodySha: sectionSha)
    }

    private static func replace(_ op: CloudOperation, _ input: Input) -> Outcome {
        guard let text = op.text, let expected = op.expectBodySha else { return .failed("The cloud sent an incomplete replacement.") }
        guard MCPPolicy(input.settings).canWrite(noteID: op.path) else { return .failed("“\(op.path)” is no longer a note an AI tool may write in.") }
        let note: (Data, DiskState, String)
        switch readNote(op.path, input.root) { case .success(let v): note = v; case .failure(let o): return o }
        let (_, state, current) = note
        let bodySha = MCPToolbox.bodyHash(text)
        if current == text { return .applied(path: op.path, sha: state.sha256, bodySha: bodySha) }      // written before, and not acknowledged
        guard MCPToolbox.bodyHash(current) == expected else {
            return .skippedEdited("The note has been edited since it was contributed, so it was left as it is.")
        }
        let data = Data(text.utf8)
        do { _ = try NoteWriter.save(data, to: input.root.appendingPathComponent(op.path), expecting: state.sha256) }
        catch SaveError.conflict { return .retry("The note changed while it was being updated, so it was left as it is.") }
        catch SaveError.missing { return .failed("“\(op.path)” is no longer there, so nothing was updated.") }
        catch { return .retry("The note could not be saved safely, so it was left as it is.") }
        _ = try? MCPLedgerFile.update(in: input.root) { $0.record(op.id, .init(path: op.path, sha: bodySha, at: input.now(), source: op.source, tool: "create_note")) }
        return .applied(path: op.path, sha: DiskState.hash(data), bodySha: bodySha)
    }
}
