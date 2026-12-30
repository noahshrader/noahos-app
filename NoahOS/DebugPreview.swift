#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devPreview` (with `-devWorkspace` and `-devNote` on a disposable workspace holding the preview test
    /// note) drives the live-preview editor in the real text view: which markers show, that hidden markers take no
    /// room, that the text itself is never touched, and what typing, formatting and the keyboard do.
    func runPreviewScenario() {
        Task { @MainActor in
            let s = Scenario()
            let check = s.check, wait = s.wait
            guard await wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView, let storage = tv.textStorage, let layout = tv.textLayoutManager, let content = tv.textContentStorage else {
                check("editor became ready", false); s.finish()
            }
            tv.undoManager?.groupsByEvent = false
            let original = tv.string, ns = original as NSString
            let bodySize = NSFont.preferredFont(forTextStyle: .body).pointSize

            func at(_ s: String, after: Int = 0) -> NSRange { ns.range(of: s, range: NSRange(location: after, length: ns.length - after)) }
            func size(_ i: Int) -> CGFloat { (storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? -1 }
            func color(_ i: Int) -> NSColor? { storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor }
            func caret(_ i: Int) { tv.setSelectedRange(NSRange(location: i, length: 0)) }
            func width(_ r: NSRange) -> CGFloat {
                guard let start = content.location(content.documentRange.location, offsetBy: r.location),
                      let end = content.location(start, offsetBy: r.length), let range = NSTextRange(location: start, end: end) else { return -1 }
                var total: CGFloat = 0
                layout.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in total += frame.width; return true }
                return total
            }
            func line(startingWith prefix: String) -> NSRange { ns.lineRange(for: at(prefix)) }
            /// One undo step, as a real key event would make it (this scenario has no key events).
            func undoable(_ change: () -> Void) { tv.undoManager?.beginUndoGrouping(); change(); tv.undoManager?.endUndoGrouping() }
            /// Undo announces nothing to the text view, so the editor restyles on the next turn of the main loop: let it.
            func undo() async { tv.undoManager?.undo(); try? await Task.sleep(for: .milliseconds(50)) }

            check("the buffer is the file, byte for byte", original == editor.text && !editor.isDirty)

            // headings and emphasis: markers never show, wherever the caret is
            let bold = at("**bold**"), h1 = at("# Heading one"), h2 = at("## Heading two")
            caret(0)
            check("a closed bold marker is hidden", size(bold.location) < 1 && color(bold.location) == .clear)
            check("hidden markers take no room", width(NSRange(location: bold.location, length: 2)) < 1 && width(NSRange(location: NSMaxRange(bold) - 2, length: 2)) < 1)
            check("the bold text keeps its room", width(NSRange(location: bold.location + 2, length: 4)) > 10)
            check("bold text is bold", (storage.attribute(.font, at: bold.location + 3, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true)
            check("a heading marker is hidden", size(h1.location) < 1 && size(h1.location + 3) > bodySize)
            caret(bold.location + 4)
            check("the caret inside bold does not show its markers", size(bold.location) < 1 && size(NSMaxRange(bold) - 1) < 1)
            check("the toolbar learns the caret is in bold", editor.format.bold && !editor.format.italic)
            tv.setSelectedRange(NSRange(location: bold.location + 1, length: 0))
            check("the caret cannot rest inside a hidden bold marker", tv.selectedRange().location == bold.location)
            tv.setSelectedRange(NSRange(location: NSMaxRange(bold) - 1, length: 0))
            check("nor inside its closing marker", tv.selectedRange().location == NSMaxRange(bold))
            caret(h2.location + 5)
            check("the caret on a heading does not show its # marker", size(h2.location) < 1 && editor.format.heading == 2)
            tv.setSelectedRange(NSRange(location: h2.location + 1, length: 0))
            check("the caret cannot rest inside a hidden heading marker", tv.selectedRange().location == h2.location + 3)
            caret(0)

            // links and code
            let wiki = at("[[Other Note|wiki link]]")
            check("a wiki link shows only its alias", size(wiki.location) < 1 && width(NSRange(location: wiki.location + 15, length: 9)) > 10 && storage.attribute(.link, at: wiki.location + 16, effectiveRange: nil) != nil)
            let md = at("[a web link](https://example.com)")
            check("a markdown link hides its address", width(NSRange(location: md.location + 12, length: 21)) < 1 && (storage.attribute(.link, at: md.location + 2, effectiveRange: nil) as? URL)?.host == "example.com")
            caret(md.location + 4)
            check("the caret in a link shows its address, the one thing that can only be edited as text", width(NSRange(location: md.location + 12, length: 21)) > 10)
            caret(0)
            check("and it hides again when the caret leaves", width(NSRange(location: md.location + 12, length: 21)) < 1)

            // lists, tasks, quotes
            let first = line(startingWith: "- First bullet"), nested = line(startingWith: "\t- Nested")
            check("a bullet's marker takes no room", width(NSRange(location: first.location, length: 2)) < 1)
            check("a nested bullet's tab takes no room", width(NSRange(location: nested.location, length: 3)) < 1)
            tv.setSelectedRange(NSRange(location: first.location + 1, length: 0))
            check("the caret cannot rest inside a hidden bullet marker", tv.selectedRange().location == first.location + 2)
            check("the toolbar knows it is a bullet", editor.format.bullet)
            tv.setSelectedRange(NSRange(location: nested.location, length: 0))
            check("nor in a hidden tab", tv.selectedRange().location == nested.location + 3)
            caret(0)

            // the text is never touched by any of that, and copying gives Markdown
            check("styling and caret moves left the text alone", tv.string == original && !editor.isDirty)
            let general = NSPasteboard.general, saved = general.string(forType: .string)
            tv.setSelectedRange(NSRange(location: 0, length: ns.length))
            tv.copy(nil)
            let copied = general.string(forType: .string)
            general.clearContents(); if let saved { general.setString(saved, forType: .string) }
            check("copying gives the Markdown source", copied == original)
            caret(0)

            // typing a trigger formats
            let end = ns.length
            undoable { tv.insertText("\n## Typed heading", replacementRange: NSRange(location: end, length: 0)) }
            let typed = (tv.string as NSString).range(of: "Typed heading")
            check("typing ## makes a heading", size(typed.location) > bodySize + 2 && editor.isDirty)
            caret((tv.string as NSString).range(of: "## Typed").location - 1)
            check("its marker is already hidden, the caret still at the end", size(typed.location - 3) < 1)
            caret(typed.location)
            check("Backspace at the start of the heading takes the style off", { () -> Bool in
                undoable { _ = tv.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
                return tv.string.hasSuffix("\nTyped heading") && size((tv.string as NSString).range(of: "Typed heading").location) <= bodySize + 0.5
            }())
            await undo()
            await undo()
            check("undo takes the typing back", tv.string == original)
            check("and styles what is left", await wait(2) { !editor.format.codeBlock } && size(h2.location) < 1)

            // keys on lists
            let firstText = first.location + 2
            caret(firstText)
            undoable { _ = tv.doCommand(by: #selector(NSResponder.insertTab(_:))) }
            check("Tab indents a list item", tv.string.contains("\n\t- First bullet\n"))
            await undo()
            caret(firstText)
            undoable { _ = tv.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
            check("Backspace at the start of an item removes its marker", (tv.string as NSString).range(of: "\nFirst bullet\n").location != NSNotFound && !tv.string.contains("- First bullet"))
            await undo()
            check("and undo puts it back", tv.string == original)

            // checkbox
            let task = line(startingWith: "- [ ] Open task")
            undoable { editor.formatting.toggleChecked(atLineStart: task.location) }
            check("clicking a checkbox checks the task and nothing else", tv.string.contains("- [x] Open task") && tv.string.utf16.count == ns.length)
            undoable { editor.formatting.toggleChecked(atLineStart: task.location) }
            check("and again unchecks it", tv.string == original)

            // formatting through the toolbar's actions
            caret(at("A paragraph").location + 3)
            undoable { editor.formatting.toggle(.heading(3)) }
            check("a heading of level 3 puts ### on the line", tv.string.contains("\n### A paragraph with"))
            undoable { editor.formatting.toggle(.body) }
            check("Body takes it off", tv.string == original)
            undoable { editor.formatting.toggle(.quote) }
            check("Quote adds > ", tv.string.contains("\n> A paragraph with"))
            await undo()
            check("undo restores the line", tv.string == original)

            // a checklist starts on an empty line, keeps a normal line height with nothing after the marker, and comes off again
            let blank = ns.range(of: "\n\n").location + 1
            caret(blank)
            undoable { editor.formatting.toggle(.task) }
            check("Checklist on an empty line writes the marker there", (tv.string as NSString).substring(from: blank).hasPrefix("- [ ] \n") && tv.selectedRange() == NSRange(location: blank + 6, length: 0))
            if let layout = tv.textLayoutManager, let content = tv.textContentStorage,
               let at = content.location(content.documentRange.location, offsetBy: blank) {
                layout.ensureLayout(for: layout.documentRange)
                let height = layout.textLayoutFragment(for: at)?.layoutFragmentFrame.height ?? 0
                check("the empty item keeps a normal line height (\(Int(height)) pt)", height >= 14)
            }
            undoable { editor.formatting.toggle(.task) }
            check("Checklist again takes it off", tv.string == original)

            // cost
            let big = NSTextStorage(string: String(repeating: original, count: 300_000 / original.utf16.count + 1))
            let styler = LivePreviewStyler()
            let t0 = Date()
            styler.restyleAll(big, selection: NSRange(location: 0, length: 0))
            let full = Int(Date().timeIntervalSince(t0) * 1000)
            let t1 = Date()
            for i in 0..<20 { styler.selectionChanged(big, to: NSRange(location: i * 500 + 700, length: 0)) }
            let move = Int(Date().timeIntervalSince(t1) * 1000 / 20)
            let t2 = Date()
            for i in 0..<10 {   // a keystroke: one character typed in the middle, then restyled
                let at = big.length / 2
                big.replaceCharacters(in: NSRange(location: at, length: 0), with: "x")
                styler.textChanged(big, selection: NSRange(location: at + 1, length: 0), edited: NSRange(location: at, length: 1))
            }
            let keystroke = Int(Date().timeIntervalSince(t2) * 1000 / 10)
            check("\(big.length / 1000) K characters: styling takes \(full) ms, a caret move \(move) ms, a keystroke \(keystroke) ms (unoptimised build)", full < 1500 && move < 50 && keystroke < 150)

            // `-devHold`: stop here with the caret inside a bold span, so the window can be looked at
            if CommandLine.arguments.contains("-devHold") {
                caret(bold.location + 4)
                try? await Task.sleep(for: .seconds(25))
            }
            s.finish()
        }
    }
}
#endif
