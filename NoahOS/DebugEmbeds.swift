#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devEmbeds` (with `-devWorkspace` and `-devNote` on a disposable workspace: `Notes/Embeds.md` holding, one to a
    /// line, `![[lists.png]]`, `![[nothing.jpg]]`, `![[ENERGY STAR.pdf]]`, a long `![[…]]` name and `text ![[lists.png]]`, and
    /// `_attachments` holding a wide `lists.png` and the PDF) checks how embedded files are laid out in the real text view:
    /// a picture's line is as tall as the picture, a click selects it whole (ringed, caret not drawn, no Markdown shown, nothing
    /// typed into it; it is ringed only while the text view has the focus), Backspace deletes it, a picture follows the text's width, and the text is never changed by looking.
    func runEmbedScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView, let layout = tv.textLayoutManager, let content = tv.textContentStorage, let scroll = tv.enclosingScrollView else {
                s.check("editor became ready", false); s.finish()
            }
            guard let embeds = editor.embeds else { s.check("the editor knows where the workspace's files are", false); s.finish() }
            let original = tv.string, ns = original as NSString
            func fragment(startingWith text: String) -> PreviewFragment? {
                let at = (tv.string as NSString).range(of: text).location   // the text as it is now
                guard at != NSNotFound, let start = content.location(content.documentRange.location, offsetBy: at) else { return nil }
                layout.ensureLayout(for: layout.documentRange)
                return layout.textLayoutFragment(for: start) as? PreviewFragment
            }
            func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
            await settle()

            let lineGap = fragment(startingWith: "![[lists.png]]")?.decoration?.typography.embedGap ?? 0
            tv.setSelectedRange(NSRange(location: ns.range(of: "Last line").location, length: 0)); await settle()
            guard let picture = fragment(startingWith: "![[lists.png]]"), let look = picture.embedLook else { s.check("a picture's line is an embed", false); s.finish() }
            s.check("a picture's line is as tall as the picture and its gap (\(picture.layoutFragmentFrame.height) for \(look.size.height) + \(lineGap))", picture.layoutFragmentFrame.height == look.size.height + lineGap)
            s.check("the picture is as wide as the text and no wider (\(look.size.width))", look.size.width > 100 && look.size.width <= scroll.contentView.bounds.width)
            let missing = fragment(startingWith: "![[nothing.jpg]]")?.embedLook, pdf = fragment(startingWith: "![[ENERGY STAR.pdf]]")?.embedLook
            s.check("a file that is not there is a card that says so", { if case .notice = missing?.content { true } else { false } }())
            s.check("a file that is not a picture is a card with its kind", { if case .file = pdf?.content { true } else { false } }())
            s.check("an embed among words is left as written", fragment(startingWith: "text ![[lists.png]]")?.embedLook == nil)

            let before = picture.layoutFragmentFrame.height
            func isRinged() -> Bool { if case .embed(_, let flag)? = fragment(startingWith: "![[lists.png]]")?.decoration?.kind { flag } else { false } }
            // a note just opened has its caret at its start, on a picture there: that is no selection of it, while the text view does not have the focus
            tv.window?.makeFirstResponder(nil)
            tv.setSelectedRange(NSRange(location: ns.range(of: "![[lists.png]]").location, length: 0)); await settle()
            s.check("a picture the caret is on is not selected while the text view does not have the focus", !isRinged())
            tv.window?.makeFirstResponder(tv); await settle()
            s.check("…and is selected once it has", isRinged())
            tv.window?.makeFirstResponder(nil); await settle()
            s.check("…and not any more when it has gone", !isRinged())
            tv.window?.makeFirstResponder(tv); await settle()
            let lineEnd = NSMaxRange(ns.lineRange(for: NSRange(location: ns.range(of: "![[lists.png]]").location, length: 0))) - 1
            tv.setSelectedRange(NSRange(location: ns.range(of: "![[lists.png]]").location + 3, length: 0)); await settle()
            let selected = fragment(startingWith: "![[lists.png]]")
            var isSelected = false
            if case .embed(_, let flag)? = selected?.decoration?.kind { isSelected = flag }
            s.check("a click in a picture selects it as a whole: the caret goes to the end of its line", tv.selectedRange() == NSRange(location: lineEnd, length: 0))
            s.check("…it is ringed, its height is as it was and no Markdown shows (\(selected?.layoutFragmentFrame.height ?? 0) for \(before))", isSelected && selected?.layoutFragmentFrame.height == before)
            s.check("…and the caret is not drawn", (tv as? EditorNSTextView)?.hidesCaret == true)
            tv.insertText("x", replacementRange: tv.selectedRange())
            s.check("nothing is typed into it", tv.string == original)
            tv.setSelectedRange(NSRange(location: ns.range(of: "Last line").location, length: 0)); await settle()
            s.check("with the caret elsewhere it is not selected and the caret shows", (tv as? EditorNSTextView)?.hidesCaret == false)

            tv.setSelectedRange(NSRange(location: ns.range(of: "Last line").location, length: 0)); await settle()
            let wide = fragment(startingWith: "![[lists.png]]")?.embedLook?.size.width ?? 0
            scroll.setFrameSize(NSSize(width: scroll.frame.width * 0.7, height: scroll.frame.height))
            await settle(); await settle()
            let narrow = fragment(startingWith: "![[lists.png]]")?.embedLook?.size.width ?? 0
            s.check("a picture follows the width of the text (\(wide) then \(narrow))", narrow > 0 && narrow < wide)
            s.check("the text was never changed", tv.string == original)
            tv.setSelectedRange(NSRange(location: lineEnd, length: 0)); await settle()
            tv.doCommand(by: #selector(NSResponder.deleteBackward(_:))); await settle()   // as the key does, through the editor
            s.check("Backspace on a selected picture deletes it whole, with its line", tv.string == ns.replacingCharacters(in: ns.lineRange(for: NSRange(location: ns.range(of: "![[lists.png]]").location, length: 0)), with: ""))

            // a file dropped on the note is copied into the workspace and embedded where it was dropped, not written as its path
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("embed-scenario-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let dropped = scratch.appendingPathComponent("Dropped photo.png")
            try? FileManager.default.copyItem(at: embeds.root.appendingPathComponent("_attachments/lists.png"), to: dropped)
            let board = NSPasteboard(name: NSPasteboard.Name("devembed-\(UUID().uuidString)"))
            defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: scratch) }
            board.clearContents(); board.writeObjects([dropped as NSURL])
            let target = (tv.string as NSString).range(of: "Last line").location
            let spot = fragment(startingWith: "Last line").map { NSPoint(x: tv.textContainerOrigin.x + $0.layoutFragmentFrame.minX + 3, y: tv.textContainerOrigin.y + $0.layoutFragmentFrame.midY) }
            s.check("a file on a pasteboard is files to bring in", IncomingFiles(board) != nil)
            let words = NSPasteboard(name: NSPasteboard.Name("devembed-text-\(UUID().uuidString)"))
            words.clearContents(); words.setString("just some words", forType: .string)
            s.check("words on a pasteboard are not", IncomingFiles(words) == nil)
            words.releaseGlobally()
            // a picture with no file behind it (a screenshot) is saved as one
            let shot = NSPasteboard(name: NSPasteboard.Name("devembed-shot-\(UUID().uuidString)"))
            shot.clearContents(); shot.writeObjects([NSImage(size: NSSize(width: 8, height: 8), flipped: false) { NSColor.systemOrange.setFill(); $0.fill(); return true }])
            var made: [URL] = []
            if let incoming = IncomingFiles(shot) {
                await withCheckedContinuation { done in incoming.receive(into: scratch) { made = $0; done.resume() } }
            }
            s.check("a picture with no file is saved as a png named for the moment", made.count == 1 && made[0].lastPathComponent.hasPrefix("Pasted image 20") && made[0].pathExtension == "png" && NSImage(contentsOf: made[0]) != nil)
            shot.releaseGlobally()
            if let spot {
                _ = tv.performDragOperation(FakeDrag(board: board, window: tv.window, point: tv.convert(spot, to: nil), source: nil))
                let embedded = "![[_attachments/Dropped photo.png]]"
                s.check("the drop writes an embed of the copy and not the file's path", await s.wait(10) { tv.string.contains(embedded) } && !tv.string.contains(scratch.path))
                s.check("…on a line of its own, where it was dropped", tv.string.components(separatedBy: "\n").contains(embedded) && (tv.string as NSString).range(of: embedded).location >= target - 1)
                s.check("…the file is in the workspace", FileManager.default.fileExists(atPath: embeds.root.appendingPathComponent("_attachments/Dropped photo.png").path))
                s.check("…and it shows as the picture once the workspace has found it", await s.wait(10) {
                    layout.ensureLayout(for: layout.documentRange)
                    if case .picture? = fragment(startingWith: embedded)?.embedLook?.content { return true } else { return false }
                })
            } else {
                s.check("a place to drop was found", false)
            }
            s.finish()
        }
    }
}
#endif
