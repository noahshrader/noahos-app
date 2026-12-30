#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devExportPDF <file>` (with `-devWorkspace` and `-devNote Notes/Quarterly Planning Notes.md` on a disposable workspace in the app's container, as
    /// `ExportPDFChecks` describes) exports the open note as the File menu does and checks the PDF (`ExportPDFChecks`), an edit not yet saved being
    /// in it; then that the File menu has the item as ⇧⌘E and the text's menu has it. Prints PASS/FAIL lines to stderr and exits.
    func runExportPDFScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView else {
                s.check("editor became ready", false); s.finish()
            }
            // typed and not saved: what is exported is what is on the screen
            tv.textStorage?.append(NSAttributedString(string: "\n\nTyped but not saved."))
            let typed = tv.string
            s.check("what is exported is what is typed", noteToExport(editor.noteID)?.text == typed)
            await ExportPDFChecks.run(s, workspace: self)
            s.check("the note is as it was typed", tv.string == typed)

            @MainActor func file() -> NSMenuItem? { NSApp.mainMenu?.items.first { $0.title == "File" }?.submenu?.items.first { $0.title == NotePDF.menuTitle } }
            s.check("the File menu has Export as PDF…, as ⇧⌘E", file()?.keyEquivalent == "e" && file()?.keyEquivalentModifierMask.contains([.command, .shift]) == true)
            // (it is enabled while a window with a note is in front: checked only where the scenario's window is up)
            if tv.window != nil { s.check("it is enabled while a note is open", await s.wait(5) { file()?.isEnabled == true }) }
            let click = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: tv.bounds.midX, y: 200), modifierFlags: [], timestamp: 0, windowNumber: tv.window?.windowNumber ?? 0,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            s.check("the text's menu has Export as PDF…", click.flatMap { tv.menu(for: $0) }?.items.contains { $0.title == NotePDF.menuTitle } == true)
            s.check("the text's item is wired to the editor, and the editor to the store", tv.onExportPDF != nil && editor.exportPDFAsked != nil)
            s.finish()
        }
    }
}
#endif
