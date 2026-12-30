#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devClicks` (with `-devWorkspace` and `-devNote` on a disposable workspace: `Notes/Short.md` holding `Intro`, a
    /// blank line and `![[lists.png]]`, with no line break after it, and `_attachments/lists.png`) checks what a click at the end of
    /// a note does: the text view fills the room it is in; a click on a picture that ends the note makes a blank line under it
    /// (leaving the picture selected); a click in the space below the last line, whether it is text, a list or a picture (or the gap
    /// under one), makes a blank line and puts the caret on it, plain and not indented, and makes only one.
    func runClickScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let scroll = tv.enclosingScrollView, let window = tv.window else {
                s.check("editor became ready", false); s.finish()
            }
            func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
            func length() -> Int { tv.string.utf16.count }
            func caretAtEnd() -> Bool { tv.selectedRange() == NSRange(location: length(), length: 0) }
            func caretX(_ at: Int) -> CGFloat { tv.firstRect(forCharacterRange: NSRange(location: at, length: 0), actualRange: nil).minX }
            @MainActor func replaceAll(with text: String) async {
                editor.apply(TextEdit(range: NSRange(location: 0, length: length()), replacement: text, selection: NSRange(location: 0, length: 0))); await settle()
            }
            @MainActor func removeLastCharacter() async {
                editor.apply(TextEdit(range: NSRange(location: length() - 1, length: 1), replacement: "", selection: NSRange(location: length() - 1, length: 0))); await settle()
            }
            /// A click in the text view's empty space below the text, or, with `underPicture`, just under the last picture, inside
            /// the gap its line has.
            func clickBelow(underPicture: Bool = false) async {
                var y = tv.bounds.maxY - 6
                if underPicture, let layout = tv.textLayoutManager {
                    layout.enumerateTextLayoutFragments(from: layout.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { f in
                        if let rect = (f as? PreviewFragment)?.embedRect { y = f.layoutFragmentFrame.minY + rect.maxY + tv.textContainerOrigin.y + 2 }
                        return false
                    }
                }
                let spot = tv.convert(NSPoint(x: tv.bounds.midX, y: y), to: nil)
                let event = NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                tv.mouseDown(with: event); await settle()
            }

            await settle()
            let room = scroll.contentView.frame.height - scroll.contentInsets.top - scroll.contentInsets.bottom
            s.check("the text view fills the room it is in, though the note is short (\(tv.frame.height) for \(room))", tv.frame.height >= room - 1)

            let original = tv.string
            tv.setSelectedRange(NSRange(location: length(), length: 0)); await settle()   // on the picture: selected
            tv.onClickEmbed?(); await settle()
            s.check("a click on a picture that ends the note makes a blank line under it", tv.string == original + "\n")
            s.check("…and leaves the picture selected", tv.selectedRange() == NSRange(location: length() - 1, length: 0))
            await clickBelow()
            s.check("a click below puts the caret on that blank line, and makes no more", tv.string == original + "\n" && caretAtEnd())

            await removeLastCharacter()
            await clickBelow()
            s.check("a click below a picture makes a blank line and the caret goes to it", tv.string == original + "\n" && caretAtEnd())

            await removeLastCharacter()
            await clickBelow(underPicture: true)
            s.check("a click in the gap under the last picture is a click below it: the picture is not selected, the caret is on the new line", tv.string == original + "\n" && caretAtEnd())

            for ending in ["", "\n"] {   // a list's last item with and without a line break after it
                await replaceAll(with: "Intro\n- one\n- two" + ending)
                let before = caretX(length())   // where that line was laid out with the caret elsewhere
                await clickBelow()
                s.check("a click below a list puts the caret on a new line, not indented like the list (\(caretX(length())) against \(caretX(0)))", caretAtEnd() && abs(caretX(length()) - caretX(0)) < 1)
                s.check("…which was where the line was already (\(before) → \(caretX(length())))", ending == "" || before == caretX(length()))
            }

            await replaceAll(with: "Intro\nlast words")
            await clickBelow()
            s.check("a click below text makes a blank line and the caret goes to it", tv.string == "Intro\nlast words\n" && caretAtEnd())

            // a note that ends with a heading: the caret on the empty line under it, reached with a click, is drawn where what is typed there goes
            func drawnCaretY() -> CGFloat {
                func find(_ v: NSView) -> NSView? { v is NSTextInsertionIndicator ? v : v.subviews.lazy.compactMap(find).first }
                return find(tv).map { $0.frame.minY } ?? -1
            }
            for ending in ["", "\n"] {      // a blank line made by the click, or one the note already has
                await replaceAll(with: "## One\n- a\n- b\n##### Last heading" + ending)
                await clickBelow()
                let empty = drawnCaretY()
                editor.apply(TextEdit(range: NSRange(location: length(), length: 0), replacement: "s", selection: NSRange(location: length() + 1, length: 0))); await settle()
                s.check("a click below a heading\(ending.isEmpty ? "" : " and a blank line") puts the caret where the text typed there goes (\(empty) → \(drawnCaretY()))",
                        tv.string.hasSuffix("heading\ns") && empty >= 0 && abs(empty - drawnCaretY()) < 1)
            }
            s.finish()
        }
    }
}
#endif
