import Foundation

nonisolated struct RenameResult: Equatable, Sendable {
    let newID: String
    let rewritten: [String]                       // notes whose links were updated (by their id after the rename)
    let skipped: [(id: String, reason: String)]   // notes that link here but could not be updated

    static func == (a: RenameResult, b: RenameResult) -> Bool {
        a.newID == b.newID && a.rewritten == b.rewritten && a.skipped.map(\.id) == b.skipped.map(\.id)
    }
}

/// Renames a note and keeps `[[wiki links]]` to it working. The file is renamed first; then each note that links to it
/// is updated with the same hash-checked save as editing, so a note changed by something else meanwhile is skipped
/// and reported, never overwritten. Only the target part of a link changes: headings, aliases and every other
/// byte stay as written.
nonisolated enum NoteRenamer {
    static func rename(_ id: String, to newTitle: String, root: URL, index: VaultIndex) throws -> RenameResult {
        let newID = try VaultOperations.rename(id, to: newTitle, root: root)
        guard newID != id else { return RenameResult(newID: id, rewritten: [], skipped: []) }

        var rewritten: [String] = [], skipped: [(id: String, reason: String)] = []
        let sources = [id] + (index.backlinks[id] ?? [])          // the note itself may link to itself
        for source in sources {
            let current = source == id ? newID : source
            let url = root.appendingPathComponent(current)
            guard let (data, state) = NoteWriter.read(url) else { skipped.append((current, "it could not be read")); continue }
            guard case .editable(let text) = NoteContent.decode(data) else { skipped.append((current, "it is read-only")); continue }
            guard let updated = rewrite(text, sourceFolder: index.notesByID[source]?.folder ?? "", from: id, to: newID, index: index) else { continue }
            do {
                _ = try NoteWriter.save(Data(updated.utf8), to: url, expecting: state.sha256)
                rewritten.append(current)
            } catch SaveError.conflict { skipped.append((current, "it changed while renaming")) }
            catch { skipped.append((current, error.localizedDescription)) }
        }
        return RenameResult(newID: newID, rewritten: rewritten, skipped: skipped)
    }

    /// `text` with every link that pointed at `oldID` now pointing at `newID`, or nil if nothing needs to change.
    /// `index` describes the vault as it was before the rename.
    static func rewrite(_ text: String, sourceFolder: String, from oldID: String, to newID: String, index: VaultIndex) -> String? {
        let result = NSMutableString(string: text)
        var changed = false
        for link in WikiLinkFinder.find(in: text).reversed() where !link.target.isEmpty {
            guard case .found(oldID) = index.resolveNote(link.target, from: sourceFolder) else { continue }
            let replacement = newTarget(for: link.target, from: oldID, to: newID, index: index)
            if replacement != link.target { result.replaceCharacters(in: link.targetRange, with: replacement); changed = true }
        }
        return changed ? result as String : nil
    }

    /// Keeps the style the link was written in: a bare name stays a bare name (unless the new name is shared with another
    /// note, where only a path is unambiguous), a path stays a path, and `.md` stays if it was there.
    private static func newTarget(for target: String, from oldID: String, to newID: String, index: VaultIndex) -> String {
        let hadExtension = target.lowercased().hasSuffix(".md")
        let newPath = String(newID.dropLast(3))
        let newName = (newPath as NSString).lastPathComponent
        let shared = (index.noteIDsByName[PathKey.normalize(newName)] ?? []).contains { $0 != oldID }
        let asPath = target.contains("/") || shared
        return (asPath ? newPath : newName) + (hadExtension ? ".md" : "")
    }
}
