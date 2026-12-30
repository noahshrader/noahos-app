#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devCodeBlocks` (with `-devWorkspace` and `-devNote` on a disposable workspace, any note with text) checks how a code block
    /// is made and left: the third backtick typed on a line of its own makes the block at once, closed, with the caret inside it and no
    /// fence to see; backticks typed in code, or after other text, are only backticks; a click below a block that ends the note puts the
    /// caret on a line of its own under it, and Backspace there takes the line away again; a block's copy button shows while the pointer is over the block
    /// (and not over the text above it), and a click on it copies the code, between the fences, and moves no caret.
    func runCodeBlockScenario() {
        Task { @MainActor in
            let s = Scenario()
            if CommandLine.arguments.contains("-devDark") { NSApp.appearance = NSAppearance(named: .darkAqua) }      // for the picture
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let window = tv.window else { s.check("editor became ready", false); s.finish() }
            func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
            func length() -> Int { tv.string.utf16.count }
            @MainActor func replaceAll(with text: String, caret: Int? = nil) async {
                editor.apply(TextEdit(range: NSRange(location: 0, length: length()), replacement: text, selection: NSRange(location: caret ?? text.utf16.count, length: 0))); await settle()
            }
            @MainActor func type(_ text: String) async { for c in text { tv.insertText(String(c), replacementRange: tv.selectedRange()); await settle() } }

            await replaceAll(with: "Intro\n")
            await type("``")
            s.check("two backticks are only backticks", tv.string == "Intro\n``")
            await type("`")
            s.check("the third makes a closed block, with the caret on an empty line inside it", tv.string == "Intro\n```\n\n```" && tv.selectedRange() == NSRange(location: 10, length: 0))
            await type("a`")
            s.check("backticks typed in the code are only backticks", tv.string == "Intro\n```\na`\n```")

            await replaceAll(with: "word``")
            await type("`")
            s.check("after other text, the third backtick is typed as it is", tv.string == "word```")

            // a click below a block that ends the note: the caret is on a line under it, and the box does not take that line in
            await replaceAll(with: "Intro\n\n```\none\ntwo\n```", caret: 0)
            let spot = tv.convert(NSPoint(x: tv.bounds.midX, y: tv.bounds.maxY - 6), to: nil)
            tv.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            await settle(); await settle()
            s.check("a click below the block makes a line under its closing fence and the caret goes to it", tv.string.hasSuffix("two\n```\n") && tv.selectedRange() == NSRange(location: length(), length: 0))
            tv.doCommand(by: #selector(NSResponder.deleteBackward(_:))); await settle()
            s.check("Backspace on that line takes it away and puts the caret at the end of the code", tv.string.hasSuffix("two\n```") && tv.selectedRange() == NSRange(location: 18, length: 0))
            // the copy button: over the block, and only then
            await replaceAll(with: "Intro\n\n```\none\ntwo\n```", caret: 0)
            let origin = tv.textContainerOrigin
            func fragments() -> [PreviewFragment] {
                var found: [PreviewFragment] = []
                tv.textLayoutManager?.enumerateTextLayoutFragments(from: tv.textLayoutManager?.documentRange.location, options: [.ensuresLayout]) { fragment in
                    if let fragment = fragment as? PreviewFragment { found.append(fragment) }
                    return true
                }
                return found
            }
            func windowPoint(_ p: CGPoint) -> NSPoint { tv.convert(NSPoint(x: p.x + origin.x, y: p.y + origin.y), to: nil) }
            func event(_ type: NSEvent.EventType, at p: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            func pointer(over fragment: PreviewFragment) async {
                tv.mouseMoved(with: event(.mouseMoved, at: windowPoint(CGPoint(x: fragment.layoutFragmentFrame.midX, y: fragment.layoutFragmentFrame.midY)))); await settle()
            }
            guard let intro = fragments().first(where: { !$0.isInCodeBlock }), let code = fragments().first(where: \.isInCodeBlock) else { s.check("the note has its text and its block", false); s.finish() }
            s.check("a block's copy button is not shown until the pointer is over the block", fragments().allSatisfy { $0.copyRect == nil })
            await pointer(over: code)
            s.check("…and then it is, once, on the block's first line of code", fragments().filter { $0.copyRect != nil }.count == 1)
            await pointer(over: intro)
            s.check("…and goes when the pointer leaves the block", fragments().allSatisfy { $0.copyRect == nil })
            await pointer(over: code)
            if let holder = fragments().first(where: { $0.copyRect != nil }), let box = holder.copyRect {
                let frame = holder.layoutFragmentFrame
                tv.mouseDown(with: event(.leftMouseDown, at: windowPoint(CGPoint(x: frame.minX + box.midX, y: frame.minY + box.midY)))); await settle()
                s.check("a click on it copies the code between the fences, and moves no caret", NSPasteboard.general.string(forType: .string) == "one\ntwo" && tv.selectedRange() == NSRange(location: 0, length: 0))
            } else { s.check("the button is there to click", false) }
            if let name = LaunchArguments.value(after: "-devPicture") { window.writeDebugPicture(named: name) }
            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(6)) }      // to look at the button
            s.finish()
        }
    }
}
#endif
