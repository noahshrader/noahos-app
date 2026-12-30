import Foundation

/// The Scratchpad: one note, `Scratchpad.md` at the top of the workspace, that the app keeps there (the Mac makes it, empty, if it is not there) and the phone has a
/// tab for. Not part of the planner.
nonisolated enum Scratchpad {
    static let name = "Scratchpad"
    static let symbol = "pencil.and.scribble"

    /// The workspace's Scratchpad: the note of that name (in any case) at the top of the workspace; nil until there is one.
    static func note(in index: WorkspaceIndex) -> NoteRecord? {
        index.noteIDsByPathKey[PathKey.normalize(name)].flatMap { index.notesByID[$0] }
    }
}
