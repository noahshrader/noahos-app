import SwiftUI

/// Notes open in windows of their own. Each window has its own editor (the main window's follows the list's selection), kept here,
/// like the main one, so that unsaved edits outlive the view; a window is named by a token, not by its note, so that it can follow
/// its note when that is renamed or moved. Every editor is saved, flushed and told of changes on disk together.
extension WorkspaceStore {
    /// Every editor there is: the main window's and those of the note windows.
    var openEditors: [NoteEditor] { [editor].compactMap { $0 } + windowEditors.values }

    /// The token of the window that shows `id`, making one if the note has none yet. Opening that window (`openWindow(value:)`)
    /// brings an open one to the front.
    func windowToken(for id: String) -> UUID? {
        if let existing = windowEditors.first(where: { $0.value.noteID == id })?.key { return existing }
        guard let editor = makeEditor(for: id) else { return nil }
        let token = UUID()
        windowEditors[token] = editor
        return token
    }

    /// Opens the windows the person left open in this workspace (`LastPlace.windows`), each under the token it had: one macOS has already brought back with the app, with its
    /// place and size, is brought forward and not made twice, so this does not depend on macOS having kept it (it does not when the person has it close windows on quitting).
    func reopenWindows(using openWindow: OpenWindowAction) {
        for token in Array(windowsToRestore.keys) where restoreWindow(token) { openWindow(id: NoteWindow.id, value: token) }
    }

    /// Whether the window named `token` has an editor: it has one while it is open, and one that macOS has brought back from the last run (the window is kept, with
    /// its place and size, by its token) is given one here, for the note it showed when the person left, if that is still there. False closes it.
    func restoreWindow(_ token: UUID) -> Bool {
        if windowEditors[token] != nil { return true }
        guard let id = windowsToRestore.removeValue(forKey: token), let root = workspaceURL,
              ICloudFile.availability(of: root.appendingPathComponent(id)) != nil,      // a note not on this device yet is still the person's
              let editor = makeEditor(for: id) else { return false }
        windowEditors[token] = editor
        return true
    }

    /// Opens the note's window (`windowToken(for:)`): the one it has, brought to the front, or a new one.
    func openWindow(for id: String, using openWindow: OpenWindowAction) {
        if let token = windowToken(for: id) { openWindow(id: NoteWindow.id, value: token) }
    }

    /// The Scratchpad, in a window of its own as any note is: nothing happens until the workspace has one (`ensureScratchpad`).
    func openScratchpadWindow(using openWindow: OpenWindowAction) {
        if let note = Scratchpad.note(in: index) { self.openWindow(for: note.id, using: openWindow) }
    }

    /// Whether the window `window` may show the note of `token`: the first window to ask may, and any other for the same token may not. A window macOS brings back with the app and one
    /// `reopenWindows` opens can be two for one token (macOS brings its windows back after the app's own task has run, and then `openWindow` has none to bring forward), and the
    /// later one closes instead of showing the note twice.
    func claimWindow(_ token: UUID, as window: UUID) -> Bool {
        if let owner = windowOwners[token], owner != window { return false }
        windowOwners[token] = window
        return true
    }

    /// The window `window` is closed: if it showed the note of `token` (a window that was refused it did not), the note is saved and let go of.
    func releaseWindow(_ token: UUID, as window: UUID) {
        guard windowOwners[token] == window else { return }
        windowOwners[token] = nil
        closeWindow(token)
    }

    /// The note of `token` is saved and let go of.
    func closeWindow(_ token: UUID) {
        windowEditors.removeValue(forKey: token)?.close()
    }

    func closeAllWindows() {
        for token in Array(windowEditors.keys) { closeWindow(token) }
    }

    /// Notes were renamed, moved or trashed: each window follows its note to where `newID` says it is, or, with nil, is closed
    /// (its view sees its token go).
    func moveWindows(_ newID: (String) -> String?) {
        for (token, old) in windowEditors {
            let id = newID(old.noteID)
            guard id != old.noteID else { continue }
            old.close()
            if let id, let moved = makeEditor(for: id) { windowEditors[token] = moved } else { windowEditors.removeValue(forKey: token) }
        }
    }
}
