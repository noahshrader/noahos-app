#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devLinks` (with `-devWorkspace` on a disposable workspace holding `Notes/A.md`, `# A` and a line `see text now`,
    /// and `-devNote Notes/A.md`) checks the links: the sheet Insert Link opens, filled in with the selection, which makes the link
    /// from what is typed in it; the same command with the caret in the link opens Edit Link, which changes it or takes it away; and an
    /// address at the end of a line, which Return makes a link.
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
            editor.editLink()
            s.check("Insert Link opens a sheet", await s.wait(5) { window.attachedSheet != nil })
            guard let sheet = window.attachedSheet, let boxes = Optional(fields(in: sheet)), boxes.count == 2 else { s.check("the sheet has a link and a name field", false); s.finish() }
            s.check("…with the selection as the name and no link yet", boxes[1].stringValue == "text" && boxes[0].stringValue.isEmpty)
            s.check("…which cannot be accepted without a link", button("OK", in: sheet)?.isEnabled == false)
            type("x.y/a", into: boxes[0])
            s.check("…and can once there is one", button("OK", in: sheet)?.isEnabled == true)
            s.check("…and has no Remove for a link that is not there yet", button("Remove", in: sheet)?.isHidden == true)
            button("OK", in: sheet)?.performClick(nil)
            s.check("OK puts the link where the selection was", await s.wait(5) { tv.string.contains("see [text](https://x.y/a) now") })

            // the same command, with the caret in the link, is Edit Link
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: "text").location + 2, length: 0))
            s.check("the caret in a link is in the format", await s.wait(5) { editor.format.link })
            editor.editLink()
            s.check("Edit Link opens a sheet", await s.wait(5) { window.attachedSheet != nil })
            guard let edit = window.attachedSheet, case let editBoxes = fields(in: edit), editBoxes.count == 2 else { s.check("the edit sheet has two fields", false); s.finish() }
            s.check("…with the link's address and name", editBoxes[0].stringValue == "https://x.y/a" && editBoxes[1].stringValue == "text")
            s.check("…and a Remove", button("Remove", in: edit)?.isHidden == false)
            type("z.w", into: editBoxes[0])
            type("renamed", into: editBoxes[1])
            button("OK", in: edit)?.performClick(nil)
            s.check("OK changes the link", await s.wait(5) { tv.string.contains("see [renamed](https://z.w) now") })

            tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: "renamed").location + 2, length: 0))
            editor.editLink()
            s.check("Edit Link opens again", await s.wait(5) { window.attachedSheet != nil })
            button("Remove", in: window.attachedSheet ?? window)?.performClick(nil)
            s.check("Remove leaves the name as plain text", await s.wait(5) { tv.string.contains("see renamed now") && !tv.string.contains("z.w") })

            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            tv.insertText("\nhttps://a.b", replacementRange: tv.selectedRange())
            tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            s.check("Return makes an address at the end of the line a link", tv.string.hasSuffix("\n[https://a.b](https://a.b)\n"))
            s.finish()
        }
    }
}
#endif
