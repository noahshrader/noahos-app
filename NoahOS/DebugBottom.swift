#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devBottom` (with `-devWorkspace` and `-devNote` on a disposable workspace: `Notes/Long.md`, a note several
    /// screens long with properties and many headings, that ends with a bulleted list, a blank line, a picture on a line of its own and a line break, with the picture
    /// in `_attachments`, and `Notes/Other.md`, a short note) checks the end of a long note: however it was reached (a jump, scrolling,
    /// a window made wider or narrower, another note and back), there is only the bottom margin under the last line, and the empty
    /// last line, which has no text of its own, is a plain line of text wherever the caret is (TextKit lays it out from the
    /// paragraph above it, a picture's, unless the caret is on it; see `LivePreviewStyler.paragraphForLayout`).
    func runBottomScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let layout = tv.textLayoutManager, let scroll = tv.enclosingScrollView, let window = tv.window else {
                s.check("editor became ready", false); s.finish()
            }
            func settle() async { try? await Task.sleep(for: .milliseconds(400)) }
            let margin = tv.textContainerInset.height
            func lastFragment(layingOut: Bool = false) -> NSTextLayoutFragment? {
                var last: NSTextLayoutFragment?
                layout.enumerateTextLayoutFragments(from: layout.documentRange.endLocation, options: layingOut ? [.reverse, .ensuresLayout] : [.reverse]) { last = $0; return false }
                return last
            }
            /// How far the text view reaches under the last line's fragment.
            func underLastLine() -> CGFloat { tv.frame.height - ((lastFragment()?.layoutFragmentFrame.maxY ?? 0) + tv.textContainerOrigin.y) }
            func hasOnlyTheMargin() -> Bool { abs(underLastLine() - margin) < 2 }   // the frame is rounded up
            /// The height of the empty last line, which has no text.
            func emptyLineHeight() -> CGFloat { lastFragment(layingOut: true)?.textLineFragments.last?.typographicBounds.height ?? -1 }
            func caretX(_ at: Int) -> CGFloat { tv.firstRect(forCharacterRange: NSRange(location: at, length: 0), actualRange: nil).minX }
            func scrollTo(_ y: CGFloat) { scroll.contentView.scroll(to: NSPoint(x: 0, y: y - scroll.contentInsets.top)); scroll.reflectScrolledClipView(scroll.contentView) }
            /// Scrolled down a page at a time, as a person would.
            func scrollToEndByPages() async {
                var steps = 0
                while scroll.contentView.bounds.maxY < tv.frame.height - 1, steps < 400 {
                    scrollTo(min(scroll.contentView.bounds.minY + 600, tv.frame.height - scroll.contentView.bounds.height) + scroll.contentInsets.top)
                    try? await Task.sleep(for: .milliseconds(60)); steps += 1
                }
                await settle()
            }
            await settle()

            // a click in the middle of a note that has just been opened and scrolled there puts the caret there and does not move the note
            var reached: CGFloat = 0           // scrolled a page at a time to the middle, as a person does
            while reached < 0.5 * tv.frame.height { reached += 400; scrollTo(reached); try? await Task.sleep(for: .milliseconds(40)) }
            await settle()
            let viewed = scroll.contentView.bounds.origin.y
            let spot = tv.convert(NSPoint(x: tv.bounds.midX, y: scroll.contentView.bounds.midY), to: nil)
            /// Where on the screen the text under the click is: what the person sees move, if the text moves under them.
            let anchor = tv.characterIndexForInsertion(at: tv.convert(spot, from: nil))
            func screenY() -> CGFloat {
                guard let content = tv.textContentStorage, let location = content.location(content.documentRange.location, offsetBy: anchor),
                      let fragment = layout.textLayoutFragment(for: location) else { return -1 }
                return fragment.layoutFragmentFrame.minY - scroll.contentView.bounds.origin.y
            }
            let seenAt = screenY(), heightBefore = tv.frame.height
            // a click is a press and a release: the release is queued first, so that the text view's tracking of the press ends at once
            window.postEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!, atStart: true)
            window.makeFirstResponder(nil)                  // as when the note was just opened: the focus is in the list, and the click brings it into the text
            window.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            await settle()
            s.check("a click in the middle of a note leaves the caret there, not at the end (\(tv.selectedRange().location) of \(tv.string.utf16.count))", tv.selectedRange().location < tv.string.utf16.count - 200)
            s.check("…and the note does not scroll (\(viewed) → \(scroll.contentView.bounds.origin.y))", abs(scroll.contentView.bounds.origin.y - viewed) < 40)
            s.check("…and the text under the click stays where it was on the screen (\(seenAt) → \(screenY()); the text view was \(heightBefore) high, and is \(tv.frame.height))", abs(screenY() - seenAt) < 2)

            tv.scrollToEndOfDocument(nil); await settle()   // a jump, which lays out nothing in between
            s.check("jumping straight to the end, there is only the bottom margin under the last line (\(underLastLine()))", hasOnlyTheMargin())

            let text = tv.string as NSString
            let inList = text.range(of: "\n- ", options: .backwards).location + 3
            for (name, at) in [("on the picture", text.length - 1), ("in a list", inList), ("at the top", 0), ("on the last line", text.length)] {
                tv.setSelectedRange(NSRange(location: at, length: 0)); await settle()
                tv.scrollToEndOfDocument(nil); await settle()
                s.check("with the caret \(name), the empty line that ends the note is a line of text (\(emptyLineHeight()) high) with only the margin below it (\(underLastLine()))",
                        emptyLineHeight() > 0 && emptyLineHeight() < 25 && hasOnlyTheMargin())
            }
            tv.setSelectedRange(NSRange(location: inList, length: 0)); await settle()
            let before = (emptyLineHeight(), caretX(text.length))
            tv.setSelectedRange(NSRange(location: text.length, length: 0)); await settle()
            s.check("moving the caret from a list to the last line changes nothing, so nothing jumps when it arrives (\(before) → \((emptyLineHeight(), caretX(text.length))))", before == (emptyLineHeight(), caretX(text.length)))

            var worst: CGFloat = 0
            for fraction in [0, 0.4, 0.1, 0.7, 0.05, 0.5, 0, 0.9, 0.3] as [CGFloat] {   // up and down the note, then to the end
                scrollTo(fraction * tv.frame.height); try? await Task.sleep(for: .milliseconds(150))
                tv.scrollToEndOfDocument(nil); try? await Task.sleep(for: .milliseconds(250))
                worst = max(worst, abs(underLastLine() - margin))
            }
            s.check("however the note was scrolled before, the end has only the bottom margin (off by \(worst))", worst < 2)

            scrollTo(0); await settle()
            await scrollToEndByPages()
            s.check("scrolled to the end a page at a time, there is only the bottom margin (\(underLastLine()))", hasOnlyTheMargin())
            for (name, factor) in [("wider", 1.5), ("narrower", 0.6)] {
                var frame = window.frame; frame.size.width *= factor; window.setFrame(frame, display: true); await settle()
                await scrollToEndByPages()
                s.check("…and still when the window is made \(name) (\(underLastLine()))", hasOnlyTheMargin())
            }

            // one text view, many notes
            let longNote = noteSelection
            for id in ["Notes/Other.md", longNote] {
                noteSelection = id
                _ = await s.wait(10) { self.editor?.noteID == id && self.editor?.status == .ready && self.editor?.textView?.string == self.editor?.text }
                await settle()
                if id == "Notes/Other.md" {
                    let room = (scroll.contentView.frame.height - scroll.contentInsets.top - scroll.contentInsets.bottom).rounded(.down)
                    s.check("a short note after the long one: the text view is no taller than the room it is in (\(tv.frame.height) for \(room))", tv.frame.height <= room + 1)
                } else {
                    await scrollToEndByPages()
                    s.check("the long note again: only the bottom margin under the last line (\(underLastLine()))", hasOnlyTheMargin())
                }
            }
            s.finish()
        }
    }
}
#endif
