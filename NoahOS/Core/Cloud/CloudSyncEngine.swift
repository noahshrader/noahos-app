import Foundation

/// One synchronization of the cloud copy with this Mac's vault, and nothing else: the Mac says what it holds (a manifest of the notes in scope, each by the
/// hash of its file), the cloud says what it lacks, the Mac sends those notes and the links that changed, and notes the Mac no longer has are removed from the
/// copy. The copy is derived data and the vault is never written here. Every run starts again from the manifest, so an interrupted or repeated run is harmless.
actor CloudSyncEngine {
    struct Input: Sendable {
        var root: URL
        var index: VaultIndex
        var settings: MCPSettings
        /// The index shows the whole vault as it is now: no scan under way, no scan that was cancelled. Only then may a missing note mean a removed one.
        var scanComplete: Bool
        /// The person agreed to a removal of many notes the cloud held back (`Report.confirmation`).
        var confirmRemovals = false
    }

    struct Confirmation: Equatable, Sendable { var count: Int; var total: Int }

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
        /// Removals not asked for because the vault may not be fully shown.
        var removalsHeldBack = false
    }

    /// The most text sent in one request (Vercel takes 4.5 MB; this stays far below), and the most notes.
    static let batchBytes = 900_000
    static let batchNotes = 50
    static let maxNoteBytes = 1_000_000

    private let transport: CloudTransport
    private struct Cached { var modified: Date; var size: Int; var sha: String }
    private var cache: [String: Cached] = [:]

    init(transport: CloudTransport) { self.transport = transport }

    func sync(_ input: Input) async throws -> Report {
        var report = Report()
        let scope = CloudScope(input.settings)

        let inScope = input.index.notes.filter { scope.includes($0.id) }

        // 1. The cloud learns the settings (permissions, sign-in, what is copied) and drops what fell out of scope. It is told whether it holds every note of the vault, since only then
        //    can it know that the name of a note is its alone (a note an AI adds links to others by name only then).
        let settings: JSONValue = try .object(["settings": CloudWire.settingsJSON(input.settings, namesComplete: inScope.count == input.index.notes.count)])
        let pushed: CloudSettingsAnswer = try await call("settings", settings)
        report.purged = pushed.purged

        // 2. What this Mac holds.
        var entries: [CloudManifestEntry] = []
        var hashes: [String: String] = [:]      // the links hash of each listed note
        for note in inScope {
            try Task.checkCancellation()
            let linked = (input.index.backlinks[note.id] ?? []).filter(scope.includes)
            let links = CloudWire.linksHash(linked)
            if note.byteCount > Self.maxNoteBytes { report.tooLarge.append(note.id); continue }
            guard let sha = sha(of: note, root: input.root) else {
                report.unavailable += 1
                entries.append(CloudManifestEntry(path: note.id, sha: nil, links: links))
                continue
            }
            entries.append(CloudManifestEntry(path: note.id, sha: sha, links: links))
            hashes[note.id] = links
        }
        report.inScope = inScope.count

        // 3. What the cloud lacks.
        let answer: CloudManifestAnswer = try await call("manifest", Wrapped(entries: entries))
        report.unchanged = answer.unchanged

        // 4. Notes it needs, in batches. A note read now that is not as the manifest said is sent as it is (its hash goes with it).
        var batch: [CloudNoteUpload] = [], batchSize = 0
        func flush() async throws {
            guard !batch.isEmpty else { return }
            let sent: CloudNotesAnswer = try await call("notes", Wrapped(notes: batch))
            report.uploaded += sent.stored
            report.rejected += sent.rejected
            batch = []; batchSize = 0
        }
        for id in answer.need {
            try Task.checkCancellation()
            guard let note = input.index.notesByID[id], let (data, state) = NoteWriter.read(input.root.appendingPathComponent(id)), data.count <= Self.maxNoteBytes else { continue }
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

        // 6. Notes the Mac no longer has. Only from a vault shown whole: a scan that is under way or was cut short lists fewer notes than there are.
        if !answer.stale.isEmpty {
            if !input.scanComplete || input.index.notes.isEmpty {
                report.removalsHeldBack = true
            } else {
                let (status, removal): (Int, CloudRemoveAnswer) = try await callAllowing([200, 409], "remove", RemoveRequest(paths: answer.stale, confirm: input.confirmRemovals))
                report.removed = removal.removed
                if status == 409 || removal.needsConfirmation { report.confirmation = Confirmation(count: removal.count, total: removal.total) }
            }
        }
        return report
    }

    /// A note as the cloud is sent it: its text as `read_note` gives it, the hash of its file, and who links to it among the notes in scope.
    static func upload(for note: NoteRecord, data: Data, sha: String, index: VaultIndex, scope: CloudScope) -> CloudNoteUpload {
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
        catch { throw CloudError(message: "The cloud's answer was not understood.") }
    }

    static func reason(status: Int, data: Data) -> String {
        switch status {
        case 401: return "The cloud does not accept this Mac's device token."
        case 503: return "The cloud copy is switched off at the server."
        case 413: return "The cloud refused a request as too large."
        default:
            let detail = JSONValue.parse(data)?["error"]?.string
            return "The cloud answered with an error (\(status))" + (detail.map { ": " + $0 } ?? ".")
        }
    }
}
