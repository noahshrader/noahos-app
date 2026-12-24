#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devCodeBlocks` (with `-devVault` and `-devNote` on a disposable vault, any note with text) checks how a code block
    /// is made and left: the third backtick typed on a line of its own makes the block at once, closed, with the caret inside it and no
    /// fence to see; backticks typed in code, or after other text, are only backticks; a click below a block that ends the note puts the
    /// caret on a line of its own under it, and Backspace there takes the line away again.
    func runCodeBlockScenario() {
        Task { @MainActor in
            let s = Scenario()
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
            if let name = LaunchArguments.value(after: "-devPicture") { window.writeDebugPicture(named: name) }
            s.finish()
        }
    }
}
#endif
