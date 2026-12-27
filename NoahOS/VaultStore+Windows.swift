import SwiftUI

/// Notes open in windows of their own. Each window has its own editor (the main window's follows the list's selection), kept here,
/// like the main one, so that unsaved edits outlive the view; a window is named by a token, not by its note, so that it can follow
/// its note when that is renamed or moved. Every editor is saved, flushed and told of changes on disk together.
extension VaultStore {
    /// Every editor there is: the main window's, the right sidebar's Scratchpad's and those of the note windows.
    var openEditors: [NoteEditor] { [editor, scratchpadEditor].compactMap { $0 } + windowEditors.values }

    /// The token of the window that shows `id`, making one if the note has none yet. Opening that window (`openWindow(value:)`)
    /// brings an open one to the front.
    func windowToken(for id: String) -> UUID? {
        if let existing = windowEditors.first(where: { $0.value.noteID == id })?.key { return existing }
        guard let editor = makeEditor(for: id) else { return nil }
        let token = UUID()
        windowEditors[token] = editor
        return token
    }

    /// Opens the note's window (`windowToken(for:)`): the one it has, brought to the front, or a new one.
    func openWindow(for id: String, using openWindow: OpenWindowAction) {
        if let token = windowToken(for: id) { openWindow(id: NoteWindow.id, value: token) }
    }

    /// The Scratchpad, in a window of its own as any note is: nothing happens until the vault has one (`ensureScratchpad`).
    func openScratchpadWindow(using openWindow: OpenWindowAction) {
        if let note = Scratchpad.note(in: index) { self.openWindow(for: note.id, using: openWindow) }
    }

    /// Makes the right sidebar's editor the vault's Scratchpad's: made once the vault has one, let go of when it has none, or another note is it.
    func syncScratchpadEditor() {
        let id = Scratchpad.note(in: index)?.id
        guard scratchpadEditor?.noteID != id else { return }
        scratchpadEditor?.close()
        scratchpadEditor = id.flatMap { makeEditor(for: $0) }
    }

    /// The window was closed: its note is saved and let go of.
    func closeWindow(_ token: UUID) {
        windowEditors.removeValue(forKey: token)?.close()
    }

    func closeAllWindows() {
        for token in Array(windowEditors.keys) { closeWindow(token) }
        scratchpadEditor?.close()
        scratchpadEditor = nil
    }

    /// Notes were renamed, moved or trashed: each window follows its note to where `newID` says it is, or, with nil, is closed
    /// (its view sees its token go).
    func moveWindows(_ newID: (String) -> String?) {
        if let scratchpad = scratchpadEditor, newID(scratchpad.noteID) != scratchpad.noteID {      // the sidebar's follows `Scratchpad.note` again once it has moved
            scratchpad.close()
            scratchpadEditor = nil
        }
        for (token, old) in windowEditors {
            let id = newID(old.noteID)
            guard id != old.noteID else { continue }
            old.close()
            if let id, let moved = makeEditor(for: id) { windowEditors[token] = moved } else { windowEditors.removeValue(forKey: token) }
        }
    }
}
