import Foundation

nonisolated struct FolderMoveResult: Sendable {
    let newPath: String
    let moves: [String: String]                    // every note that moved: old id to new id
    let rewritten: [String]                        // notes whose links were updated (by their id after the move)
    let skipped: [(id: String, reason: String)]    // notes that link into the folder but could not be updated
}

/// Moves a folder into another and keeps `[[wiki links]]` that name its notes by path working. The folder is moved
/// first, as one operation; then links are rewritten the way a rename does it (`NoteRenamer`): hash-checked, only the
/// target part of a link, never over a note that changed meanwhile.
nonisolated enum FolderMover {
    static func move(_ folder: String, into parent: String, root: URL, index: VaultIndex) throws -> FolderMoveResult {
        let newPath = try VaultOperations.moveFolder(folder, into: parent, root: root)
        guard newPath != folder else { return FolderMoveResult(newPath: folder, moves: [:], rewritten: [], skipped: []) }
        var moves: [String: String] = [:]
        for note in index.notes where FolderPath.isWithin(note.id, folder: folder) { moves[note.id] = FolderPath.afterMoving(note.id, from: folder, to: newPath) }
        let (rewritten, skipped) = NoteRenamer.rewriteLinks(afterMoving: moves, root: root, index: index)
        return FolderMoveResult(newPath: newPath, moves: moves, rewritten: rewritten, skipped: skipped)
    }
}
