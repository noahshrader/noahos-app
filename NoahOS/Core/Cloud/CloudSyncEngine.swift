import Foundation

/// One synchronization of the cloud copy with this Mac's workspace, and nothing else: the Mac says what it holds (a manifest of the notes in scope, each by the
/// hash of its file), the cloud says what it lacks, the Mac sends those notes and the links that changed, and notes the Mac no longer has are removed from the
/// copy. The copy is derived data and the workspace is never written here. Every run starts again from the manifest, so an interrupted or repeated run is harmless. The phone runs it
/// too, sending only notes (`Input.notesOnly`) and listing only those that changed since the cloud last had them (`listed`); a device that sends a note older than the copy's (it has not yet received the other's change) does not replace it (the cloud keeps
/// the newer), and sends it again once it has.
actor CloudSyncEngine {
    struct Input: Sendable {
        var root: URL
        var index: WorkspaceIndex
        var settings: MCPSettings
        /// The index shows the whole workspace as it is now: no scan under way, no scan that was cancelled. Only then may a missing note mean a removed one.
        var scanComplete: Bool
        /// The person agreed to a removal of many notes the cloud held back (`Report.confirmation`).
        var confirmRemovals = false
        /// Only the notes are sent, as the phone sends them: the Mac keeps the copy's settings, its ledger and what it removes, since the phone's view of the workspace (which iCloud brings
        /// it later than the Mac's own) is not one to take a note away by.
        var notesOnly = false
    }

    /// A removal the cloud held back, of `count` of the `total` notes it holds, and the folders those notes are in, the most first (`folders(of:)`), so the person can see
    /// what would go before agreeing.
    struct Confirmation: Equatable, Sendable {
        var count: Int
        var total: Int
        var folders: [CloudFolderCount] = []
    }

    /// The folders `paths` are in, by their first two levels ("Areas/Health"; a note at the top of the workspace is under ""), the most notes first, then by name.
    static func folders(of paths: [String]) -> [CloudFolderCount] {
        let counts = Dictionary(grouping: paths) { path in
            let parts = path.split(separator: "/").dropLast()
            return parts.prefix(2).joined(separator: "/")
        }.mapValues(\.count)
        return counts.map { CloudFolderCount(name: $0.key, notes: $0.value) }.sorted { ($0.notes, $1.name) > ($1.notes, $0.name) }
    }

    struct Report: Equatable, Sendable {
        var inScope = 0
        var uploaded = 0
        var removed = 0
        var purged = 0
        var unchanged = 0
        /// Notes in scope that cannot be read on this Mac now (an iCloud file not downloaded): the copy keeps what it has.
        var unavailable = 0
        /// Notes too large for the copy: left out of it (and so removed from it if it held an older version).
        var tooLarge: [String] = []
        var rejected: [CloudNotesAnswer.Rejected] = []
        /// Removals the cloud held back because they are many: the person is asked.
        var confirmation: Confirmation?
        /// Removals not asked for because the workspace may not be fully shown.
        var removalsHeldBack = false
    }

    /// The most text sent in one request (Vercel takes 4.5 MB; this stays far below), and the most notes.
    static let batchBytes = 900_000
    static let batchNotes = 50
    static let maxNoteBytes = 1_000_000

    private let transport: CloudTransport
    private struct Cached { var modified: Date; var size: Int; var sha: String }
    private var cache: [String: Cached] = [:]

    /// The ledger entries the cloud was already told of in this session (it keeps the first it hears of an id, so nothing is sent twice).
    private var ledgerSent: Set<String> = []
    /// Notes the cloud refused (the copy is full), with the hash refused: not sent again unchanged until the copy has room again, and still reported each time.
    private var refused: [String: (sha: String, reason: String)] = [:]

    /// What the cloud is known to hold of each note, as the phone last listed it (`Input.notesOnly`): the note's record (modified date and size) and its links hash, as they were when a run that
    /// listed them succeeded. A phone run lists only the notes whose record or links differ from this, so after an edit it checks and sends one note, and with nothing changed it asks nothing of the
    /// cloud at all. The Mac always lists every note: what it does not list, the cloud takes as removed.
    private struct Listed: Equatable { var modified: Date; var size: Int; var links: String }
    private var listed: [String: Listed] = [:]
    /// When a phone run last listed every note in scope: one does again at least this often (and on the first run, when nothing is known), so whatever the cloud lost meanwhile (a copy made
    /// again, a note the Mac removed and the phone still has) is sent again.
    private var listedWhole: Date?
    static let wholeListingInterval: TimeInterval = 60 * 60
    private let now: @Sendable () -> Date

    init(transport: CloudTransport, now: @escaping @Sendable () -> Date = Date.init) { self.transport = transport; self.now = now }

    func sync(_ input: Input) async throws -> Report {
        var report = Report()
        let scope = CloudScope(input.settings)

        let inScope = input.index.notes.filter { scope.includes($0.id) }

        // 1. The cloud learns the settings (permissions, sign-in, what is copied) and drops what fell out of scope. It is told whether it holds every note of the workspace, since only then
        //    can it know that the name of a note is its alone (a note an AI adds links to others by name only then).
        if !input.notesOnly {
            let settings: JSONValue = try .object(["settings": CloudWire.settingsJSON(input.settings, namesComplete: inScope.count == input.index.notes.count)])
            let pushed: CloudSettingsAnswer = try await call("settings", settings)
            report.purged = pushed.purged

            // 1b. What AI tools contributed through this Mac's own MCP (the workspace's ledger), so that an id used there is a duplicate in the cloud too, whether or not its note is still
            //     there or in the copy: an old contribution must never bring back a note the person deleted. Only ids and paths go, never text.
            //     Not when nothing is to be copied (the copy turned off and deleted): then nothing at all is sent.
            if input.settings.cloudAll || !input.settings.cloudFolders.isEmpty { try await seedLedger(root: input.root) }
            if pushed.purged > 0 { refused = [:] }
        }

        // 2. What this Mac holds: every note, or on the phone those that changed since the cloud last had them (`listed`).
        let whole = !input.notesOnly || listedWhole.map { now().timeIntervalSince($0) >= Self.wholeListingInterval } ?? true
        var entries: [CloudManifestEntry] = []
        var hashes: [String: String] = [:]      // the links hash of each listed note
        var listing: [String: Listed] = [:]      // what each note listed with a hash is, to be kept once the run has succeeded
        for note in inScope {
            try Task.checkCancellation()
            let linked = (input.index.backlinks[note.id] ?? []).filter(scope.includes)
            let links = CloudWire.linksHash(linked)
            if note.byteCount > Self.maxNoteBytes { report.tooLarge.append(note.id); continue }
            let record = Listed(modified: note.modified, size: note.byteCount, links: links)
            if !whole, listed[note.id] == record { continue }      // as the cloud last had it: not checked, not listed
            guard let sha = sha(of: note, root: input.root) else {
                report.unavailable += 1
                // Listed without a hash, the cloud keeps what it has: said in a whole listing, and not again in a partial one, which would otherwise ask the cloud for nothing on
                // every run for each note not on the phone. It is listed with its hash once it is here.
                if whole { entries.append(CloudManifestEntry(path: note.id, sha: nil, links: links)) }
                continue
            }
            entries.append(CloudManifestEntry(path: note.id, sha: sha, links: links))
            hashes[note.id] = links
            listing[note.id] = record
        }
        report.inScope = inScope.count
        if !whole, entries.isEmpty { return report }      // nothing changed: nothing asked of the cloud

        // 3. What the cloud lacks.
        let answer: CloudManifestAnswer = try await call("manifest", Wrapped(entries: entries))
        report.unchanged = answer.unchanged

        // 4. Notes it needs, in batches. A note read now that is not as the manifest said is sent as it is (its hash goes with it).
        var batch: [CloudNoteUpload] = [], batchSize = 0
        var unsent = Set(answer.need)      // what the cloud asked for and has not been sent: not kept as the cloud's
        func flush() async throws {
            guard !batch.isEmpty else { return }
            let sent: CloudNotesAnswer = try await call("notes", Wrapped(notes: batch))
            report.uploaded += sent.stored
            report.rejected += sent.rejected
            unsent.subtract(batch.map(\.path))
            unsent.formUnion(sent.rejected.map(\.path))
            let sha = Dictionary(batch.map { ($0.path, $0.sha) }, uniquingKeysWith: { a, _ in a })
            for r in sent.rejected { if let h = sha[r.path] { refused[r.path] = (h, r.reason) } }
            batch = []; batchSize = 0
        }
        for id in answer.need {
            try Task.checkCancellation()
            guard let note = input.index.notesByID[id], let (data, state) = NoteWriter.read(input.root.appendingPathComponent(id)), data.count <= Self.maxNoteBytes else { continue }
            if let before = refused[id], before.sha == state.sha256 { report.rejected.append(.init(path: id, reason: before.reason)); continue }
            let upload = Self.upload(for: note, data: data, sha: state.sha256, index: input.index, scope: scope)
            batch.append(upload); batchSize += data.count
            if batchSize >= Self.batchBytes || batch.count >= Self.batchNotes { try await flush() }
        }
        try await flush()

        // 5. Links that changed without the note changing.
        let linkUploads: [CloudLinksUpload] = answer.needLinks.map { id in
            let linked = (input.index.backlinks[id] ?? []).filter(scope.includes)
            return CloudLinksUpload(path: id, linkedFrom: linked, linksHash: CloudWire.linksHash(linked))
        }
        for start in stride(from: 0, to: linkUploads.count, by: 200) {
            let _: JSONValue = try await call("links", Wrapped(links: Array(linkUploads[start..<min(start + 200, linkUploads.count)])))
        }

        // The cloud now has what was listed, but what it asked for and did not get (unreadable, refused, the copy full): those are listed again next time.
        if input.notesOnly {
            if whole { listed = [:]; listedWhole = now() }
            for (id, record) in listing where !unsent.contains(id) { listed[id] = record }
        }

        // 6. Notes the Mac no longer has. Only from a workspace shown whole: a scan that is under way or was cut short lists fewer notes than there are.
        if !answer.stale.isEmpty, !input.notesOnly {
            if !input.scanComplete || input.index.notes.isEmpty {
                report.removalsHeldBack = true
            } else {
                let (status, removal): (Int, CloudRemoveAnswer) = try await callAllowing([200, 409], "remove", RemoveRequest(paths: answer.stale, confirm: input.confirmRemovals))
                report.removed = removal.removed
                if removal.removed > 0 { refused = [:] }      // room again: what was refused is tried again next time
                if status == 409 || removal.needsConfirmation { report.confirmation = Confirmation(count: removal.count, total: removal.total, folders: Self.folders(of: answer.stale)) }
            }
        }
        return report
    }

    private struct LedgerSeed: Encodable { var entries: [CloudLedgerEntry] }

    private func seedLedger(root: URL) async throws {
        guard let ledger = try? MCPLedgerFile.load(in: root) else { return }      // unreadable: nothing to say, and the file is never touched
        let new = ledger.entries.filter { !ledgerSent.contains($0.key) }.sorted { $0.key < $1.key }
        for start in stride(from: 0, to: new.count, by: 500) {
            try Task.checkCancellation()
            let chunk = new[start..<min(start + 500, new.count)]
            let (status, _): (Int, JSONValue) = try await callAllowing([200, 404], "ledger", LedgerSeed(entries: chunk.map { CloudLedgerEntry(id: $0.key, tool: $0.value.tool, path: $0.value.path, sha: $0.value.sha, source: $0.value.source, at: CloudWire.iso($0.value.at)) }))
            if status == 404 { return }      // a cloud not yet updated to know of it: the copy goes on, and it is told at the next sync that finds it
            ledgerSent.formUnion(chunk.map(\.key))
        }
    }

    /// A note as the cloud is sent it: its text as `read_note` gives it, the hash of its file, and who links to it among the notes in scope.
    static func upload(for note: NoteRecord, data: Data, sha: String, index: WorkspaceIndex, scope: CloudScope) -> CloudNoteUpload {
        let linked = (index.backlinks[note.id] ?? []).filter(scope.includes)
        return CloudNoteUpload(path: note.id, sha: sha, title: note.title, modified: CloudWire.iso(note.modified), created: CloudWire.iso(note.created),
                               body: text(of: data), linkedFrom: linked, linksHash: CloudWire.linksHash(linked))
    }

    // MARK: Files

    private func sha(of note: NoteRecord, root: URL) -> String? {
        if note.contentSkipped { return nil }
        let url = root.appendingPathComponent(note.id)
        guard ICloudFile.availability(of: url) == .local else { return nil }   // never fetched here: a note not on this Mac is not read, and not taken for gone
        if let hit = cache[note.id], hit.modified == note.modified, hit.size == note.byteCount { return hit.sha }
        guard let (_, state) = NoteWriter.read(url) else { return nil }
        cache[note.id] = Cached(modified: note.modified, size: note.byteCount, sha: state.sha256)
        return state.sha256
    }

    /// A note's text as `read_note` gives it, whether or not the editor could change it.
    static func text(of data: Data) -> String {
        switch NoteContent.decode(data) { case .editable(let t), .readOnly(let t, _): t }
    }

    // MARK: Requests

    private struct Wrapped: Encodable {
        var entries: [CloudManifestEntry]?
        var notes: [CloudNoteUpload]?
        var links: [CloudLinksUpload]?
        init(entries: [CloudManifestEntry]) { self.entries = entries }
        init(notes: [CloudNoteUpload]) { self.notes = notes }
        init(links: [CloudLinksUpload]) { self.links = links }
    }

    private struct RemoveRequest: Encodable { var paths: [String]; var confirm: Bool }

    private func call<Response: Decodable>(_ operation: String, _ body: some Encodable) async throws -> Response {
        try await callAllowing([200], operation, body).1
    }

    private func callAllowing<Response: Decodable>(_ allowed: Set<Int>, _ operation: String, _ body: some Encodable) async throws -> (Int, Response) {
        let (status, data) = try await transport.post(operation, body: JSONEncoder().encode(body))
        guard allowed.contains(status) else { throw CloudError(message: Self.reason(status: status, data: data)) }
        do { return (status, try JSONDecoder().decode(Response.self, from: data)) }
        catch { throw CloudError(message: "The cloud’s answer was not understood.") }
    }

    static func reason(status: Int, data: Data) -> String {
        switch status {
        case 401: return "The cloud does not accept this Mac’s device token."
        case 503: return "The cloud copy is switched off at the server."
        case 413: return "The cloud refused a request as too large."
        default:
            let detail = JSONValue.parse(data)?["error"]?.string
            return "The cloud answered with an error (\(status))" + (detail.map { ": " + $0 } ?? ".")
        }
    }
}
