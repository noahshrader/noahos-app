import Foundation

/// The Scratchpad: one note, `Scratchpad.md` at the top of the vault, that the app keeps there (the Mac makes it, empty, if it is not there) and the phone has a
/// tab for. Not part of the planner.
nonisolated enum Scratchpad {
    static let name = "Scratchpad"
    static let symbol = "pencil.and.scribble"

    /// The vault's Scratchpad: the note of that name (in any case) at the top of the vault; nil until there is one.
    static func note(in index: VaultIndex) -> NoteRecord? { note(named: name, in: index) }

    /// The Scratchpad an older version kept in the planner folder: to be moved to the top of the vault.
    static func inPlanner(_ plannerFolder: String, in index: VaultIndex) -> NoteRecord? {
        note(named: FolderPath.join(DailyNote.plannerFolder(plannerFolder), name), in: index)
    }

    private static func note(named path: String, in index: VaultIndex) -> NoteRecord? {
        index.noteIDsByPathKey[PathKey.normalize(path)].flatMap { index.notesByID[$0] }
    }
}
