#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devInline` (with `-devWorkspace` on a disposable workspace holding `Notes/A.md`, `# A` and a line `see text now`,
    /// and `-devNote Notes/A.md`) checks bold, italic, strike and code asked for at an empty caret: nothing is written until something
    /// is typed, which is then written inside the style, and no Markdown shows; and that inline code has its box. It ends with a code
    /// span and, under it, a caret that has inline code pending, to be looked at (`-devHold`).
    func runInlineScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.contains("see text now") == true }), let editor, let tv = editor.textView else {
                s.check("the note loaded", false); s.finish()
            }
            @MainActor func atEnd() { tv.setSelectedRange(NSRange(location: (tv.string as NSString).length - 1, length: 0)) }   // the end of the last line, before its line break
            let original = tv.string
            func indicator(in view: NSView) -> NSTextInsertionIndicator? {
                (view as? NSTextInsertionIndicator) ?? view.subviews.lazy.compactMap(indicator(in:)).first
            }
            /// How far the drawn caret is right of where the text puts it (nil if there is no caret view).
            @MainActor func caretOffset() async -> CGFloat? {
                try? await Task.sleep(for: .milliseconds(300))   // the caret view is moved when AppKit next updates it
                guard let window = tv.window, let caret = window.contentView.flatMap(indicator(in:)) else { return nil }
                let edge = tv.convert(window.convertFromScreen(tv.firstRect(forCharacterRange: tv.selectedRange(), actualRange: nil)), from: nil).minX
                return caret.convert(caret.bounds, to: tv).minX - edge
            }
            let room = (tv as? EditorNSTextView)?.inlineCodeCaret.look?.padding ?? 0
            @MainActor func reset(_ text: String) {
                editor.apply(TextEdit(range: NSRange(location: 0, length: (tv.string as NSString).length), replacement: text, selection: NSRange(location: 0, length: 0)))
            }

            atEnd()
            editor.formatting.toggle(.bold)
            s.check("bold at the caret writes nothing", tv.string == original)
            s.check("…and lights the bold control", editor.format.bold)
            editor.formatting.toggle(.bold)
            s.check("…and asking again takes it back", !editor.format.bold && tv.string == original)
            editor.formatting.toggle(.bold)
            tv.insertText("hi", replacementRange: tv.selectedRange())
            s.check("what is typed is written bold", tv.string == "# A\n\nsee text now**hi**\n")
            s.check("…with the caret after it", tv.selectedRange() == NSRange(location: (original as NSString).length - 1 + 6, length: 0))
            tv.insertText("!", replacementRange: tv.selectedRange())
            s.check("…and typing goes on inside it", tv.string == "# A\n\nsee text now**hi!**\n")
            tv.insertText(" ", replacementRange: tv.selectedRange())
            s.check("…a space goes after it, so that no Markdown shows", tv.string == "# A\n\nsee text now**hi!** \n" && editor.format.bold)
            tv.insertText("you", replacementRange: tv.selectedRange())
            s.check("…and the span takes in the words after it", tv.string == "# A\n\nsee text now**hi! you**\n")
            tv.insertText(" ", replacementRange: tv.selectedRange())
            tv.setSelectedRange(NSRange(location: 3, length: 0))
            s.check("…which is not asked for any more", !editor.format.italic && editor.pending.styles.isEmpty)

            reset(original)
            atEnd()
            editor.formatting.toggle(.italic); editor.formatting.toggle(.strike)
            s.check("italic and strike together write nothing", tv.string == original && editor.format.italic && editor.format.strike)
            tv.insertText("x", replacementRange: tv.selectedRange())
            s.check("…and are written round what is typed", tv.string == "# A\n\nsee text now~~*x*~~\n")

            reset(original)
            atEnd()
            editor.formatting.toggle(.bold)
            tv.setSelectedRange(NSRange(location: 3, length: 0))
            s.check("moving the caret forgets what was asked for", !editor.format.bold)
            atEnd()
            tv.insertText("y", replacementRange: tv.selectedRange())
            s.check("…so that what is typed is plain", tv.string == "# A\n\nsee text nowy\n")

            reset("# A\n\nsee `code` here\n\nand \n")
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length - 1, length: 0))
            editor.formatting.toggle(.code)
            s.check("code at the caret writes nothing, and shows the room for the box", tv.string == "# A\n\nsee `code` here\n\nand \n" && (tv as? EditorNSTextView)?.inlineCodeCaret.state == .waiting(at: (tv.string as NSString).length - 1))
            editor.focusText()
            let waiting = await caretOffset()
            s.check("the caret is in the room of the box, where typing starts (\(waiting ?? -1) in, room \(room))", waiting.map { abs($0 - room) < 1.5 } == true)
            editor.formatting.toggle(.code)
            let back = await caretOffset()
            s.check("…and it is back where it was when the style is taken back", back.map { abs($0) < 1.5 } == true && (tv as? EditorNSTextView)?.inlineCodeCaret.state == .idle)
            editor.formatting.toggle(.code)
            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(14)) }   // to look at
            tv.insertText("typed", replacementRange: tv.selectedRange())
            do {   // the text starts where the caret was, plus the room at the box's side, and the box ends as far past it
                let ns = tv.string as NSString, r = ns.range(of: "typed"), layout = tv.textLayoutManager!, content = tv.textContentStorage!
                func x(_ range: NSRange) -> ClosedRange<CGFloat>? {
                    guard let a = content.location(content.documentRange.location, offsetBy: range.location), let b = content.location(a, offsetBy: range.length),
                          let text = NSTextRange(location: a, end: b) else { return nil }
                    var found: ClosedRange<CGFloat>?
                    layout.enumerateTextSegments(in: text, type: .standard, options: []) { _, f, _, _ in found = f.minX...f.maxX; return false }
                    return found
                }
                                if let text = x(r), let lead = x(NSRange(location: r.location - 1, length: 1)), let trail = x(NSRange(location: NSMaxRange(r), length: 1)) {
                    s.check("inline code has its room at both sides of the text (\(lead.upperBound - lead.lowerBound) and \(trail.upperBound - trail.lowerBound), room \(room))",
                            abs(text.lowerBound - lead.lowerBound - room) < 0.1 && abs(trail.upperBound - trail.lowerBound - room) < 0.1)
                } else { s.check("the inline code's text was laid out", false) }
            }
            let typing = await caretOffset()
            s.check("while typing goes on in it, the caret is before the room at the box's end, not after it", typing.map { abs($0 + room) < 1.5 } == true)
            s.check("what is typed is inline code, with the box it has", tv.string == "# A\n\nsee `code` here\n\nand `typed`\n" && !editor.format.italic && editor.format.code)
            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(40)) }   // to look at
            s.finish()
        }
    }
}
#endif
