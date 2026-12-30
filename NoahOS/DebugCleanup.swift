#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devCleanup` (with `-devWorkspace` on a disposable workspace holding `Notes/Open.md` and `Notes/Closed.md`, each
    /// messy, and `-devNote Notes/Open.md`) checks Clean Up Formatting: in an open note it is one undoable change that keeps the caret
    /// in its text, and in a note that is not open it is written to the file.
    func runCleanupScenario() {
        Task { @MainActor in
            let s = Scenario()
            let messy = "\n# Plan\n\n* one\n* two\n\nClosing words.\n", clean = "### Plan\n- one\n- two\n\nClosing words.\n"
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string == messy }), let editor, let tv = editor.textView, let root = workspaceURL else {
                s.check("the open note loaded", false); s.finish()
            }
            func disk(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "<unreadable>" }

            let words = (messy as NSString).range(of: "Closing")
            tv.setSelectedRange(NSRange(location: words.location + 3, length: 0))
            cleanUpFormatting("Notes/Open.md")
            s.check("an open note is cleaned in its editor", tv.string == clean)
            s.check("…which is then unsaved", editor.isDirty)
            s.check("…with the caret in the same place in its text", (tv.string as NSString).substring(from: tv.selectedRange().location).hasPrefix("sing words"))
            await editor.save()
            s.check("…and saved as any edit is", disk("Notes/Open.md") == clean)

            tv.undoManager?.undo()
            s.check("…and it is one undo", tv.string == messy)
            tv.undoManager?.redo()
            s.check("…and a redo", tv.string == clean)

            tv.undoManager?.undo()
            let click = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 200, y: 200), modifierFlags: [], timestamp: 0, windowNumber: tv.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            let item = click.flatMap { tv.menu(for: $0) }?.items.first { $0.title == "Clean Up Formatting" }
            s.check("the text's right-click menu offers it", item != nil)
            if let item, let action = item.action { _ = item.target?.perform(action, with: item) }
            s.check("…and it cleans the open note", tv.string == clean)

            cleanUpFormatting("Notes/Closed.md")
            s.check("a note that is not open is cleaned on disk", await s.wait(5) { disk("Notes/Closed.md") == clean })
            s.finish()
        }
    }
}
#endif
