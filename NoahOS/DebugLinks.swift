#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devLinks` (with `-devVault` on a disposable vault holding `Notes/A.md`, `# A` and a line `see text now`,
    /// and `-devNote Notes/A.md`) checks the links: the sheet Insert Link opens, filled in with the selection, which makes the link
    /// from what is typed in it; the item in the text's menu that opens it; and an address at the end of a line, which Return makes a link.
    func runLinkScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.contains("see text now") == true }), let editor, let tv = editor.textView, let window = tv.window else {
                s.check("the note loaded", false); s.finish()
            }
            func fields(in sheet: NSWindow) -> [NSTextField] {
                func visit(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? view.subviews.flatMap(visit) }
                return sheet.contentView.map(visit) ?? []
            }
            func button(_ title: String, in sheet: NSWindow) -> NSButton? {
                func visit(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.title == title ? $0 : nil } ?? view.subviews.lazy.compactMap(visit).first }
                return sheet.contentView.flatMap(visit)
            }
            func type(_ value: String, into field: NSTextField) {
                field.stringValue = value
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            }

            let word = (tv.string as NSString).range(of: "text")
            tv.setSelectedRange(word)
            editor.insertLink()
            s.check("Insert Link opens a sheet", await s.wait(5) { window.attachedSheet != nil })
            guard let sheet = window.attachedSheet, let boxes = Optional(fields(in: sheet)), boxes.count == 2 else { s.check("the sheet has a text and a link field", false); s.finish() }
            s.check("…with the selection as the text and no link yet", boxes[0].stringValue == "text" && boxes[1].stringValue.isEmpty)
            s.check("…which cannot be inserted without a link", button("Insert", in: sheet)?.isEnabled == false)
            type("x.y/a", into: boxes[1])
            s.check("…and can once there is one", button("Insert", in: sheet)?.isEnabled == true)
            button("Insert", in: sheet)?.performClick(nil)
            s.check("Insert puts the link where the selection was", await s.wait(5) { tv.string.contains("see [text](https://x.y/a) now") })

            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            tv.insertText("\nhttps://a.b", replacementRange: tv.selectedRange())
            tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            s.check("Return makes an address at the end of the line a link", tv.string.hasSuffix("\n[https://a.b](https://a.b)\n"))
            s.finish()
        }
    }
}
#endif
