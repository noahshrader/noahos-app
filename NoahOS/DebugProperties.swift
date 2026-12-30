#if DEBUG
import AppKit

/// How many properties the text view's note shows.
@MainActor private func styler_model_properties(_ tv: EditorNSTextView) -> Int {
    LivePreviewModel.parse(tv.string).properties?.properties.count ?? -1
}

extension WorkspaceStore {
    /// Debug builds only. `-devProperties` (with `-devWorkspace` and `-devNote` on a disposable note that starts with frontmatter of
    /// properties, a blank line and a line of text, `Notes/Props.md`) checks how the properties are shown and kept: drawn as a box
    /// from the first line of the frontmatter, the lines under it with no height, the caret never in them (a selection can take them in, to copy),
    /// and nothing typed, pasted or deleted in them or against them, Backspace under them going to the title.
    func runPropertiesScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let layout = tv.textLayoutManager, let content = tv.textContentStorage else {
                s.check("editor became ready", false); s.finish()
            }
            func settle() async { try? await Task.sleep(for: .milliseconds(300)) }
            func fragment(at offset: Int) -> PreviewFragment? {
                guard let start = content.location(content.documentRange.location, offsetBy: offset) else { return nil }
                layout.ensureLayout(for: layout.documentRange)
                return layout.textLayoutFragment(for: start) as? PreviewFragment
            }
            let original = tv.string, ns = original as NSString
            let textStart = NSMaxRange(ns.range(of: "\n---\n"))   // the line under the closing fence
            await settle()

            let box = fragment(at: 0)
            var isProperties = false
            if case .properties? = box?.decoration?.kind { isProperties = true }
            s.check("the frontmatter is drawn as properties from its first line", isProperties)
            s.check("…which is as tall as the box (\(box?.layoutFragmentFrame.height ?? 0))", (box?.layoutFragmentFrame.height ?? 0) > 60)
            s.check("…and the lines under it have no height", (fragment(at: ns.range(of: "tags:").location)?.layoutFragmentFrame.height ?? 99) < 1)
            s.check("the text is never changed by looking", tv.string == original)

            tv.setSelectedRange(NSRange(location: 8, length: 0)); await settle()
            s.check("a caret put in the properties rests where the text starts (\(tv.selectedRange().location))", tv.selectedRange() == NSRange(location: textStart, length: 0))
            tv.selectAll(nil); await settle()
            s.check("Select All takes in the properties, to copy them", tv.selectedRange() == NSRange(location: 0, length: ns.length))
            tv.insertText("x", replacementRange: tv.selectedRange())
            s.check("…but typing over it leaves them alone", tv.string == original)
            tv.setSelectedRange(NSRange(location: textStart, length: 0)); await settle()

            tv.insertText("x", replacementRange: NSRange(location: 8, length: 0))
            tv.insertText("", replacementRange: NSRange(location: 0, length: 10))
            tv.insertText("", replacementRange: NSRange(location: textStart - 1, length: 1))
            tv.insertText("x", replacementRange: NSRange(location: 0, length: ns.length))
            s.check("nothing is typed, deleted or replaced in them", tv.string == original)

            tv.doCommand(by: #selector(NSResponder.deleteBackward(_:))); await settle()
            let withoutBlankLine = ns.replacingCharacters(in: NSRange(location: textStart, length: 1), with: "")
            s.check("Backspace at the start of the text removes its empty first line and leaves the properties alone", tv.string == withoutBlankLine)
            s.check("…and the caret goes to the title", tv.window?.firstResponder !== tv)
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: LivePreviewModel.parse(tv.string).firstCaret, length: 0)); await settle()
            tv.doCommand(by: #selector(NSResponder.deleteBackward(_:))); await settle()
            s.check("Backspace on the first line's words goes to the title and changes nothing, a heading there kept", tv.string == withoutBlankLine && tv.window?.firstResponder !== tv)

            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: textStart, length: 0))
            tv.insertText("Typed ", replacementRange: tv.selectedRange()); await settle()
            s.check("text under them is typed as ever", tv.string == (withoutBlankLine as NSString).replacingCharacters(in: NSRange(location: textStart, length: 0), with: "Typed "))

            // editing: a value is typed in place, a list of tags is typed as text, a date is chosen, and each is one undo step
            tv.undoManager?.removeAllActions()   // so that each undo below is of what was just done and of nothing from before
            let editing = tv.properties, before = tv.string
            func replaceValue(_ text: String) { editing.view.insertText(text, replacementRange: NSRange(location: 0, length: editing.view.string.utf16.count)) }
            editing.edit(row: 1, caret: .end); await settle()
            s.check("a click on a property's value edits it in a text view laid over it", editing.active == 1 && !editing.view.isHidden && editing.view.string == "video")
            replaceValue("podcast"); await settle()
            s.check("what is typed is written into the note's properties at once", tv.string.contains("type: \"podcast\"\n") && !tv.string.contains("video"))
            s.check("…and the properties are still properties (\(styler_model_properties(tv)))", styler_model_properties(tv) == 5)
            editing.view.doCommand(by: #selector(NSResponder.insertNewline(_:))); await settle()
            s.check("Return leaves it", editing.active == nil && editing.view.isHidden)
            tv.undoManager?.undo(); await settle()
            s.check("…as one undo step (\(tv.string.utf16.count) for \(before.utf16.count): \(tv.string.prefix(60).debugDescription))", tv.string == before)

            editing.edit(row: 4, caret: .end); await settle()
            replaceValue("#ai #new-one, extra"); await settle()
            s.check("tags are typed as text, and become tags in the note", tv.string.contains("tags:\n - \"ai\"\n - \"new-one\"\n - \"extra\"\n---"))
            editing.view.doCommand(by: #selector(NSResponder.cancelOperation(_:))); await settle()
            s.check("Escape puts the value back as it was", tv.string == before && editing.active == nil)

            editing.edit(row: 0, caret: .end); await settle()
            replaceValue("Says \"hi\""); await settle()
            s.check("a value with quotes is written so it can be read back", tv.string.contains("description: \"Says \\\"hi\\\"\"") && styler_model_properties(tv) == 5)
            editing.close(); await settle()

            editing.edit(row: 3, caret: .end); await settle()
            s.check("a date is chosen in a calendar, not typed", editing.isChoosingDate && editing.active == nil)
            editing.close()
            // events end an undo group in use; here nothing is an event, so each step is made one
            guard let undo = tv.undoManager else { s.finish() }
            undo.groupsByEvent = false
            func step(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }
            func keys() -> [String] { LivePreviewModel.parse(tv.string).properties?.properties.map(\.key) ?? [] }

            // how many rows the box is drawn with, which is what the first line's decoration says
            func drawnRows() -> Int? {
                var fragment: PreviewFragment?
                layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment = $0 as? PreviewFragment; return false }
                return fragment?.propertiesLook?.rowCount
            }
            // the menu of a right click on a row's name or its value, as it is titled (a submenu's items after a colon)
            func menu(onRow row: Int, name: Bool) -> [String] {
                var fragment: PreviewFragment?
                layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment = $0 as? PreviewFragment; return false }
                guard let fragment, let look = fragment.propertiesLook, let box = fragment.propertiesRect else { return ["no properties drawn"] }
                let origin = tv.textContainerOrigin, frame = fragment.layoutFragmentFrame, value = look.valueRect(ofRow: row)
                let point = CGPoint(x: origin.x + frame.minX + box.minX + (name ? 12 : value.minX + 4), y: origin.y + frame.minY + box.minY + value.midY)
                guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: tv.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: tv.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
                      let items = tv.menu(for: event)?.items else { return ["no menu"] }
                return items.prefix { !$0.isSeparatorItem }.map { item in
                    item.submenu.map { "\(item.title):" + $0.items.map(\.title).joined(separator: ",") } ?? item.title
                }
            }
            let selectedBefore = tv.selectedRange()
            _ = menu(onRow: 4, name: true); _ = menu(onRow: 0, name: false)
            s.check("a right click in the box selects nothing (\(selectedBefore) → \(tv.selectedRange()))", tv.selectedRange() == selectedBefore)
            s.check("on a name: Remove Property, then Disable Properties, and nothing to add while it has them all (\(menu(onRow: 4, name: true)))", menu(onRow: 4, name: true) == ["Remove Property", "Disable Properties", NotePDF.menuTitle])
            s.check("on a value there is no Remove Property (\(menu(onRow: 0, name: false)))", menu(onRow: 0, name: false) == ["Disable Properties", NotePDF.menuTitle])
            step { editing.remove(row: 1) }
            s.check("the box is redrawn with the property taken out, at once (\(drawnRows() ?? -1) rows)", drawnRows() == 4)
            await settle()
            s.check("a property is removed on its own (\(keys()))", keys() == ["description", "source_url", "created", "tags"] && !tv.string.contains("type:"))
            s.check("and can be added again from the menu, on a name or in the box (\(menu(onRow: 0, name: true)), \(menu(onRow: 2, name: false)))", menu(onRow: 0, name: true) == ["Remove Property", "Add Property:Type", "Disable Properties", NotePDF.menuTitle] && menu(onRow: 2, name: false) == ["Add Property:Type", "Disable Properties", NotePDF.menuTitle])
            step { editing.add(PropertyCatalog.definition(for: "type")!) }
            s.check("and with one added, at once (\(drawnRows() ?? -1) rows)", drawnRows() == 5)
            await settle()
            s.check("it comes back in its place among the others, empty (\(keys()))", keys() == ["description", "type", "source_url", "created", "tags"] && tv.string.contains("type: \"\""))
            undo.undo(); undo.undo(); await settle()
            s.check("two undos put the note as it was (\(keys()))", keys() == ["description", "type", "source_url", "created", "tags"] && tv.string.contains("type: \"video\""))
            let textMenu = tv.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: tv.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)?.items.map(\.title) ?? []
            s.check("the text's menu has Disable Properties too (\(textMenu.prefix(4)))", textMenu.contains("Disable Properties"))
            let beforeRemoval = tv.string
            step { editing.perform(.remove) }; await settle()
            s.check("removing takes the frontmatter out, and the text under it stays, with no blank line before it (\(tv.string.debugDescription))", !tv.string.hasPrefix("---") && !tv.string.hasPrefix("\n") && tv.string.contains("Body line one.") && beforeRemoval.hasSuffix(tv.string))
            s.check("the list's menu already offers Enable, not waiting for the note to be saved and read again", propertiesChange(for: editor.noteID) == .add)
            s.check("no properties are left, so only Enable is offered", editing.change == .add && LivePreviewModel.parse(tv.string).properties == nil)
            s.check("the caret rests in the text once they are gone, after a heading's marker (\(tv.selectedRange()), \(LivePreviewModel.parse(tv.string).firstCaret))", tv.selectedRange() == NSRange(location: LivePreviewModel.parse(tv.string).firstCaret, length: 0))
            let removed = tv.string
            s.check("a note with none can be given some, and not twice", editing.change == .add)
            step { editing.perform(.add) }
            s.check("the box is drawn at once, with no wait (\(menu(onRow: 0, name: true)))", menu(onRow: 0, name: true).first == "Remove Property")
            s.check("and the list's menu offers Disable at once", propertiesChange(for: editor.noteID) == .remove)
            await settle()
            let added = LivePreviewModel.parse(tv.string).properties
            s.check("adding puts Description, Created and Tags at the top (\(added?.properties.map(\.key) ?? []))", added?.properties.map(\.key) == ["description", "created", "tags"] && tv.string.hasSuffix(removed) && editing.change == .remove)
            s.check("the caret rests under them (\(tv.selectedRange()), \(LivePreviewModel.parse(tv.string).firstCaret))", tv.selectedRange() == NSRange(location: LivePreviewModel.parse(tv.string).firstCaret, length: 0))
            undo.undo(); await settle()
            s.check("one undo takes what was added away (\(tv.string.debugDescription))", tv.string == removed)
            undo.undo(); await settle()
            s.check("one more brings back what was removed", tv.string == beforeRemoval && editing.change == .remove)
            undo.redo(); await settle(); undo.redo(); await settle()
            s.check("and redo does both again", LivePreviewModel.parse(tv.string).properties?.properties.map(\.key) == ["description", "created", "tags"])
            undo.groupsByEvent = true
            editing.edit(row: 2, caret: .end); await settle()
            replaceValue("#new #second"); await settle()
            editing.close(); await settle()
            s.check("tags can be typed into the empty row (\(LivePreviewModel.parse(tv.string).properties?.properties.last?.value as Any))", LivePreviewModel.parse(tv.string).properties?.properties.last?.value == .tags(["new", "second"]))
            s.check("the list offers to remove them from a note that has them", propertiesChange(for: editor.noteID) == .remove)
            changeProperties(of: editor.noteID); await settle()
            s.check("and removing from the list makes the same change in the open note", LivePreviewModel.parse(tv.string).properties == nil && !tv.string.hasPrefix("---"))
            s.check("a click in the properties never puts a caret there (\(tv.selectedRange()), the text starts at \(LivePreviewModel.parse(tv.string).textStart))", tv.selectedRange().location >= LivePreviewModel.parse(tv.string).textStart)
            s.finish()
        }
    }
}
#endif
