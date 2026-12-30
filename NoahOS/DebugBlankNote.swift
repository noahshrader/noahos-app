#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devBlankNote` (with `-devWorkspace` on a disposable workspace holding `A/Existing.md`) drives New Note through the real store and editor: a new note
    /// has no name and the caret in its title; it is thrown away when the person goes elsewhere with nothing in it; typing in the text keeps it, as Untitled; a name keeps it.
    func runBlankNoteScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(20, { index.notesByID["A/Existing.md"] != nil }) else { s.check("workspace indexed", false); s.finish() }
            let fm = FileManager.default
            func exists(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }
            func file(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
            @MainActor func made(_ id: String) async -> Bool { await s.wait(10) { noteSelection == id && editor?.status == .ready && exists(id) && editor?.textView?.window != nil } }

            sidebarSelection = .folder("A")
            newNote()
            s.check("a new note is made", await made("A/Untitled.md"))
            s.check("it has no name yet: the title is empty", blankNotes.contains("A/Untitled.md") && displayedTitle(of: "A/Untitled.md") == "")
            let hasCaret = await s.wait(5) { editor?.titleField.map { $0.window?.firstResponder === $0 } == true }
            s.check("the title field has the placeholder, and the caret", editor?.titleField?.placeholder?.string == "Untitled" && editor?.titleField?.string == "" && hasCaret)

            open(noteID: "A/Existing.md")
            s.check("leaving it with nothing in it throws it away", await s.wait(10) { !exists("A/Untitled.md") && index.notesByID["A/Untitled.md"] == nil })
            s.check("…and the note went to is the one open", noteSelection == "A/Existing.md" && blankNotes.isEmpty)

            newNote()
            s.check("another is made, as Untitled again", await made("A/Untitled.md"))
            newNote()
            s.check("a new note made over a blank one throws the blank one away", await s.wait(10) { noteSelection == "A/Untitled 2.md" && blankNotes == ["A/Untitled 2.md"] && exists("A/Untitled 2.md") && !exists("A/Untitled.md") && editor?.status == .ready })
            s.check("…leaving one note besides the one that was there", index.notes.filter { $0.folder == "A" }.count == 2)

            editor?.textView?.insertText("hello", replacementRange: NSRange(location: 0, length: 0))
            s.check("typing in the text gives it a name: Untitled 2", blankNotes.isEmpty && displayedTitle(of: "A/Untitled 2.md") == "Untitled 2")
            open(noteID: "A/Existing.md")
            s.check("leaving it keeps it, saved", await s.wait(10) { file("A/Untitled 2.md") == "hello" })

            newNote()
            s.check("the next one is Untitled again, as it is free", await made("A/Untitled.md"))
            rename("A/Untitled.md", to: "Named")
            s.check("a title typed gives it its name", await s.wait(10) { exists("A/Named.md") && !exists("A/Untitled.md") && blankNotes.isEmpty })
            open(noteID: "A/Existing.md")
            try? await Task.sleep(for: .seconds(1))
            s.check("…and leaving it keeps it, empty as it is", exists("A/Named.md") && index.notesByID["A/Named.md"] != nil)

            // A title is as tall as the lines it is drawn on, at every width: no blank line under it, and a word wraps only when it does not fit.
            let typography = Typography(theme: .noahShrader), probe = TitleTextView()
            probe.prepareAsTitle()
            probe.typingAttributes = typography.titleAttributes(.noteTitle)
            probe.textStorage?.setAttributedString(NSAttributedString(string: "Is your relationship a good investment Try this test - Sandrine Hoeur", attributes: probe.typingAttributes))
            let lineHeight = typography.fixedLineHeight(.noteTitle, font: typography.platformFont(.noteTitle))
            var wrong: [CGFloat] = []
            for width in stride(from: 150, through: 800, by: 1) {
                let height = probe.fittingHeight(width: CGFloat(width))
                var lines = 0
                probe.layoutManager?.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: probe.layoutManager?.numberOfGlyphs ?? 0)) { _, _, _, _, _ in lines += 1 }
                if height != (CGFloat(lines) * lineHeight).rounded(.up) { wrong.append(CGFloat(width)) }
            }
            s.check("a title's height is its lines' at every width (\(wrong.count) widths wrong)", wrong.isEmpty)
            s.finish()
        }
    }
}
#endif
