import Foundation

/// The notes open in the phone's reader screens (`NoteEditorScreen`), for what changes a note to reach them: a rename or a move leaves the note open, the same screen
/// with the same text, caret and undo, under its new name (the screen's identity is not the note's id), and a trash keeps what was typed until the note is saved where it is
/// and gone to the Trash. The Mac's `openEditors` and `windowEditors`, for a store that has screens and sessions and no editors.
@MainActor final class OpenReaders {
    /// The identity of the screen reading each note (by the note's id now), and the session each screen has open.
    private var keys: [String: UUID] = [:]
    private var sessions: [UUID: NoteFileSession] = [:]

    /// What the screen reading the note is given as its own (`.id`): the same through a rename or a move of the note (`moved`). Asked for from a screen's body, which is
    /// the one place that knows a note is about to be shown: it makes one the first time and gives the same after, so that it is safe to ask again.
    func key(of id: String) -> UUID {
        if let key = keys[id] { return key }
        let key = UUID()
        keys[id] = key
        return key
    }

    /// The screen has the note open (a screen that has gone and come back, a tab left and returned to, opens it again).
    func opened(_ session: NoteFileSession, key: UUID, of id: String) {
        sessions[key] = session
        keys[id] = key
    }

    /// The note the screen is reading now, which is not the one it was made for if the note has been renamed or moved since.
    func id(of key: UUID) -> String? { keys.first { $0.value == key }?.key }

    /// The screen is gone.
    func closed(key: UUID) {
        sessions[key] = nil
        keys = keys.filter { $0.value != key }
    }

    /// The sessions open on the note, and on every note.
    func sessions(of id: String) -> [NoteFileSession] { keys[id].flatMap { sessions[$0] }.map { [$0] } ?? [] }
    var all: [NoteFileSession] { Array(sessions.values) }
    /// The ids of the notes open.
    var ids: [String] { Array(keys.keys) }

    /// Writes what is typed in every note open, before the workspace they are in is let go of.
    func flush() { all.forEach { $0.flush() } }

    /// Notes were renamed or moved (`moves`: old id to new): their screens are theirs under the new ids.
    func moved(_ moves: [String: String]) {
        var next = keys
        for old in moves.keys { next[old] = nil }
        for (old, new) in moves { if let key = keys[old] { next[new] = key } }
        keys = next
    }

    /// Another workspace is open.
    func reset() {
        keys = [:]
        sessions = [:]
    }

    /// Writes what is typed, in the notes about to move or go (`held`: where their files still are) and in the others, which links are about to be rewritten in.
    func saveAll(held: [NoteFileSession] = []) async {
        for session in held { await session.saveBeforeMove() }
        for session in all where !held.contains(where: { $0 === session }) { await session.save() }
    }
}
