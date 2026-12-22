import Foundation

/// The Scratchpad: one note, `Scratchpad.md` at the top of the vault, that the app keeps there (the Mac makes it, empty, if it is not there) and the phone has a
/// tab for. Not part of the planner.
nonisolated enum Scratchpad {
    static let name = "Scratchpad"
    static let symbol = "pencil.and.scribble"

    /// The vault's Scratchpad: the note of that name (in any case) at the top of the vault; nil until there is one.
    static func note(in index: VaultIndex) -> NoteRecord? {
        index.noteIDsByPathKey[PathKey.normalize(name)].flatMap { index.notesByID[$0] }
    }
}
