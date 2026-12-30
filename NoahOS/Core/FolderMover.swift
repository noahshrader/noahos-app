import Foundation

nonisolated struct FolderMoveResult: Sendable {
    let newPath: String
    let moves: [String: String]                    // every note that moved: old id to new id
    let rewritten: [String]                        // notes whose links were updated (by their id after the move)
    let skipped: [(id: String, reason: String)]    // notes that link into the folder but could not be updated
}

nonisolated struct FolderMergeResult: Sendable {
    let moves: [String: String]                    // every note that moved: old id to new id
    let left: [String]                             // the notes that stayed: the other folder has a different one of the same name, or they could not be moved
    let isEmptied: Bool                            // nothing is left in the folder, and it has been removed
    let skipped: [(id: String, reason: String)]    // notes that link to a note that moved but could not be updated
}

/// Moves a folder into another, or renames it, and keeps `[[wiki links]]` that name its notes by path working. The folder is moved
/// first, as one operation; then links are rewritten the way a rename does it (`NoteRenamer`): hash-checked, only the
/// target part of a link, never over a note that changed meanwhile.
nonisolated enum FolderMover {
    static func move(_ folder: String, into parent: String, root: URL, index: WorkspaceIndex) throws -> FolderMoveResult {
        try followed(folder, to: WorkspaceOperations.moveFolder(folder, into: parent, root: root), root: root, index: index)
    }

    /// Moves the notes in `folder` into `target`, a folder that is there already, and keeps links to them working; then removes `folder` if
    /// that left nothing in it. A note that `target` has one of the same name, and the very same text, is a copy: it goes to the Trash and links
    /// follow to the one there. One that differs stays where it is (`left`), and so does what cannot be moved (a note not downloaded from iCloud
    /// yet) and anything that is not a note (a folder, a picture): nothing is replaced and nothing is lost. `blank` is what a note that nobody has
    /// written in is (the daily notes' template): of two notes that differ, one that is blank gives way to the other, as a copy does.
    static func merge(_ folder: String, into target: String, blank: Data? = nil, root: URL, index: WorkspaceIndex) throws -> FolderMergeResult {
        var moves: [String: String] = [:], left: [String] = []
        for note in index.notes where note.folder == folder {
            do { moves[note.id] = try WorkspaceOperations.moveNote(note.id, into: target, root: root) }
            catch OperationError.alreadyExists {
                if let kept = settlingClash(of: note.id, in: target, blank: blank, root: root) { moves[note.id] = kept } else { left.append(note.id) }
            }
            catch { left.append(note.id) }
        }
        let isEmptied = WorkspaceOperations.removeFolderIfEmpty(folder, root: root)
        let (_, skipped) = NoteRenamer.rewriteLinks(afterMoving: moves, root: root, index: index)
        return FolderMergeResult(moves: moves, left: left, isEmptied: isEmptied, skipped: skipped)
    }

    /// `id` has a note of the same name in `target`. A copy, or a note nobody has written in (`blank`), is trashed and the other kept; one that is
    /// blank where `id` is not is trashed and `id` moved in its place. Returns the id that links to `id` are to follow, or nil to leave both as they are.
    private static func settlingClash(of id: String, in target: String, blank: Data?, root: URL) -> String? {
        let there = FolderPath.join(target, FolderPath.name(of: id))
        guard let mine = try? Data(contentsOf: root.appendingPathComponent(id)), let theirs = try? Data(contentsOf: root.appendingPathComponent(there)) else { return nil }
        if mine == theirs || mine == blank { return (try? WorkspaceOperations.trash(id, root: root)) != nil ? there : nil }
        guard theirs == blank, (try? WorkspaceOperations.trash(there, root: root)) != nil else { return nil }
        return try? WorkspaceOperations.moveNote(id, into: target, root: root)
    }

    static func rename(_ folder: String, to name: String, root: URL, index: WorkspaceIndex) throws -> FolderMoveResult {
        try followed(folder, to: WorkspaceOperations.renameFolder(folder, to: name, root: root), root: root, index: index)
    }

    /// The folder is now at `newPath`: the links to its notes are made to say so.
    private static func followed(_ folder: String, to newPath: String, root: URL, index: WorkspaceIndex) throws -> FolderMoveResult {
        guard newPath != folder else { return FolderMoveResult(newPath: folder, moves: [:], rewritten: [], skipped: []) }
        var moves: [String: String] = [:]
        for note in index.notes where FolderPath.isWithin(note.id, folder: folder) { moves[note.id] = FolderPath.afterMoving(note.id, from: folder, to: newPath) }
        let (rewritten, skipped) = NoteRenamer.rewriteLinks(afterMoving: moves, root: root, index: index)
        return FolderMoveResult(newPath: newPath, moves: moves, rewritten: rewritten, skipped: skipped)
    }
}
