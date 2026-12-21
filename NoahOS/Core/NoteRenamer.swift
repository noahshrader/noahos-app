import Foundation

nonisolated struct RenameResult: Equatable, Sendable {
    let newID: String
    let rewritten: [String]                       // notes whose links were updated (by their id after the rename)
    let skipped: [(id: String, reason: String)]   // notes that link here but could not be updated

    static func == (a: RenameResult, b: RenameResult) -> Bool {
        a.newID == b.newID && a.rewritten == b.rewritten && a.skipped.map(\.id) == b.skipped.map(\.id)
    }
}

/// What the person is told after a note or folder was moved and the links to it were rewritten (`done` is "Renamed" or "Moved"): the notes
/// whose links could not be updated, and that notes not downloaded from iCloud were not checked. Nil when there is nothing to tell.
nonisolated func linkUpdateNotice(done: String, skipped: [(id: String, reason: String)], skippedContentCount: Int) -> String? {
    var notices: [String] = []
    if !skipped.isEmpty {
        notices.append("\(done), but links in these notes could not be updated: "
            + skipped.map { "“\(($0.id as NSString).lastPathComponent)” (\($0.reason))" }.joined(separator: ", ") + ".")
    }
    if skippedContentCount > 0 {
        notices.append("\(skippedContentCount) notes are not downloaded from iCloud yet, so links in them were not checked.")
    }
    return notices.isEmpty ? nil : notices.joined(separator: "\n\n")
}

/// Renames a note, or moves it to another folder, and keeps `[[wiki links]]` to it working. The file is renamed first; then each note that links to it
/// is updated with the same hash-checked save as editing, so a note changed by something else meanwhile is skipped
/// and reported, never overwritten. Only the target part of a link changes: headings, aliases and every other
/// byte stay as written. Moving a folder (`FolderMover`) uses the same link rewriting.
nonisolated enum NoteRenamer {
    static func rename(_ id: String, to newTitle: String, root: URL, index: VaultIndex) throws -> RenameResult {
        let newID = try VaultOperations.rename(id, to: newTitle, root: root)
        guard newID != id else { return RenameResult(newID: id, rewritten: [], skipped: []) }
        let (rewritten, skipped) = rewriteLinks(afterMoving: [id: newID], root: root, index: index)
        return RenameResult(newID: newID, rewritten: rewritten, skipped: skipped)
    }

    /// Moves a note into another folder and keeps links to it working, as a rename does.
    static func move(_ id: String, into folder: String, root: URL, index: VaultIndex) throws -> RenameResult {
        try followingLinks(of: id, to: VaultOperations.moveNote(id, into: folder, root: root), root: root, index: index)
    }

    /// Moves a note to the top of the vault (`VaultOperations.moveNoteToTop`) and keeps links to it working.
    static func moveToTop(_ id: String, root: URL, index: VaultIndex) throws -> RenameResult {
        try followingLinks(of: id, to: VaultOperations.moveNoteToTop(id, root: root), root: root, index: index)
    }

    private static func followingLinks(of id: String, to newID: String, root: URL, index: VaultIndex) throws -> RenameResult {
        guard newID != id else { return RenameResult(newID: id, rewritten: [], skipped: []) }
        let (rewritten, skipped) = rewriteLinks(afterMoving: [id: newID], root: root, index: index)
        return RenameResult(newID: newID, rewritten: rewritten, skipped: skipped)
    }

    /// Points links at the notes' new ids. `moves` maps each old id to its new id, the files are already there, and
    /// `index` describes the vault as it was before. Rewrites the notes that link to a moved note and the moved notes
    /// themselves (they may link to themselves or to each other). Returns the notes updated, by their id now, and the
    /// ones that could not be.
    static func rewriteLinks(afterMoving moves: [String: String], root: URL, index: VaultIndex) -> (rewritten: [String], skipped: [(id: String, reason: String)]) {
        var rewritten: [String] = [], skipped: [(id: String, reason: String)] = []
        var linking = Set(moves.keys.flatMap { index.backlinks[$0] ?? [] })
        linking.subtract(moves.keys)
        // A note that moved is opened only if it links to one that moved too (a folder's notes linking to each other by path): reading
        // every note of a large folder, each one coordinated with iCloud, is most of what moving it would otherwise take.
        let movedLinking = moves.keys.filter { source in
            guard let targets = index.links[source] else { return true }        // not read by the scan: whether it links is not known
            let folder = index.notesByID[source]?.folder ?? ""
            return targets.contains { if case .found(let id) = index.resolveNote($0, from: folder) { moves[id] != nil } else { false } }
        }
        for source in movedLinking.sorted() + linking.sorted(by: naturalOrder) {
            let current = moves[source] ?? source
            let url = root.appendingPathComponent(current)
            guard let (data, state) = NoteWriter.read(url) else { skipped.append((current, "it could not be read")); continue }
            guard case .editable(let text) = NoteContent.decode(data) else { skipped.append((current, "it is read-only")); continue }
            guard let updated = rewrite(text, sourceFolder: index.notesByID[source]?.folder ?? "", moves: moves, index: index) else { continue }
            do {
                _ = try NoteWriter.save(Data(updated.utf8), to: url, expecting: state.sha256)
                rewritten.append(current)
            } catch SaveError.conflict { skipped.append((current, "it changed while it was being moved")) }
            catch { skipped.append((current, error.localizedDescription)) }
        }
        return (rewritten, skipped)
    }

    /// `text` with every link to a note in `moves` now pointing at its new id, or nil if nothing needs to change.
    /// `index` describes the vault as it was before the move.
    static func rewrite(_ text: String, sourceFolder: String, moves: [String: String], index: VaultIndex) -> String? {
        let result = NSMutableString(string: text)
        var changed = false
        for link in WikiLinkFinder.find(in: text).reversed() where !link.target.isEmpty {
            guard case .found(let oldID) = index.resolveNote(link.target, from: sourceFolder), let newID = moves[oldID] else { continue }
            let replacement = newTarget(for: link.target, from: oldID, to: newID, index: index)
            if replacement != link.target { result.replaceCharacters(in: link.targetRange, with: replacement); changed = true }
        }
        return changed ? result as String : nil
    }

    /// Keeps the style the link was written in: a bare name stays a bare name (unless the new name is shared with another
    /// note, where only a path is unambiguous), a path stays a path, and `.md` stays if it was there. A link that
    /// still names the note at its new place (a bare name when only the folder changed, or the end of the path) is left alone.
    private static func newTarget(for target: String, from oldID: String, to newID: String, index: VaultIndex) -> String {
        let hadExtension = target.lowercased().hasSuffix(".md")
        let newPath = String(newID.dropLast(3))
        let newName = (newPath as NSString).lastPathComponent
        let shared = (index.noteIDsByName[PathKey.normalize(newName)] ?? []).contains { $0 != oldID }
        let written = hadExtension ? String(target.dropLast(3)) : target
        if !shared, newPath == written || newPath.hasSuffix("/" + written) { return target }   // as spelled, so a change of case is still a change
        let asPath = target.contains("/") || shared
        return (asPath ? newPath : newName) + (hadExtension ? ".md" : "")
    }
}
