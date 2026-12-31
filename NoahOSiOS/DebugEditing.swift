#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devScratchpadBar` (with `-devWorkspace` on a workspace that has a Scratchpad, and `-devTab scratchpad`) checks the Scratchpad is plain text with Markdown
/// and no formatting bar over its keyboard, prints PASS/FAIL lines to stderr, and exits.
enum ScratchpadBarScenario {
    @MainActor static func run() async {
        let s = Scenario()
        guard let tv = await EditScenario.find(s, where: { _ in true }) else { s.check("the Scratchpad's text is up", false); s.finish() }
        _ = tv.becomeFirstResponder()
        s.check("the Scratchpad is editable text", tv.isEditable)
        s.check("it has no bar over its keyboard", tv.inputAccessoryView == nil && tv.keyboardBar == nil)
        s.finish()
    }
}

/// Debug builds only. `-devEdit` (with `-devWorkspace` on a disposable workspace holding `Notes/E.md`, and `-devFolder Notes -devNote Notes/E.md`)
/// drives the note's real text view through what typing, the bar above the keyboard and a tap do (the simulator cannot be tapped or typed
/// in), checks the text and the file after each, prints PASS/FAIL lines to stderr, and exits. It overwrites that note.
enum EditScenario {
    @MainActor static func run(workspace: PhoneWorkspace, workspaceRoot: URL) async {
        let s = Scenario()
        let file = workspaceRoot.appendingPathComponent("Notes/E.md")
        func disk() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        guard let tv = await find(s, where: { $0.contains("see text now") }), s.checkNow("the note opened as editable text", tv.isEditable) else { s.finish() }
        _ = tv.becomeFirstResponder()      // as when the person taps into the note: typing goes through the delegate
        s.check("a note has the bar over its keyboard", tv.inputAccessoryView === tv.formatBar)
        let original = tv.text ?? ""
        s.check("the text is the file, byte for byte", original == disk())
        let opened = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date
        try? await Task.sleep(for: .seconds(3))     // opening, styling and a caret in the text write nothing
        s.check("opening the note changed no byte, and did not touch the file", disk() == original
                && (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date == opened)
        func range(of string: String) -> NSRange { (tv.text as NSString).range(of: string) }
        func put(_ caret: Int, length: Int = 0) { tv.selectedRange = NSRange(location: caret, length: length) }
        /// A moment, as there is between one thing a person does and the next: the system's undo groups what happens in one turn of the run loop.
        func tick() async { try? await Task.sleep(for: .milliseconds(120)) }
        func bar(_ action: FormatBar.Action) { tv.formatBar.perform(action) }
        /// What the keyboard does: asks the delegate, and inserts what it lets through.
        func type(_ string: String) { tv.typeAsKeyboard(string) }
        func backspace() {
            let selected = tv.selectedRange
            let range = selected.length > 0 ? selected : NSRange(location: max(0, selected.location - 1), length: min(1, selected.location))
            if tv.delegate?.textView?(tv, shouldChangeTextIn: range, replacementText: "") ?? true { tv.deleteBackward() }
        }

        // Return continues a list, Backspace on its empty marker takes the marker away, and undo and redo walk back and forward
        put(NSMaxRange(range(of: "- two")))
        type("\n")
        await tick()
        s.check("Return continues the list", tv.text.contains("- two\n- \n\n"))
        let afterReturn = tv.text ?? ""
        backspace()
        await tick()
        s.check("Backspace on the empty marker takes it away, not half of it", !tv.text.contains("- \n") && tv.text.contains("- two\n"))
        tv.undoManager?.undo()
        await tick()
        s.check("undo brings the marker back", tv.text == afterReturn)
        tv.undoManager?.redo()
        await tick()
        s.check("redo takes it away again", !tv.text.contains("- \n"))
        tv.undoManager?.undo()
        await tick()
        tv.undoManager?.undo()
        await tick()
        s.check("undo twice is the note as it was", tv.text == original)

        // the keyboard goes down: the text lets go of being the first responder, and shake and three-finger undo (which use the first responder's undo manager) have a stand-in
        put(0)
        type("zz")
        await tick()
        _ = tv.resignFirstResponder()
        try? await Task.sleep(for: .milliseconds(300))
        let standIn = tv.window?.subviews.first { $0.isFirstResponder }
        s.check("with the keyboard down a stand-in is the first responder, with the text's undo manager", standIn?.undoManager === tv.undoManager && tv.undoManager?.canUndo == true)
        standIn?.undoManager?.undo()
        await tick()
        s.check("…and undoing there is the note as it was", tv.text == original)
        // the app goes to the background while the text has the keyboard: the text lets go of it, and has it again when the app is back
        _ = tv.becomeFirstResponder()
        await tick()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        s.check("a note that has the keyboard puts it away when the app goes to the background", !tv.isFirstResponder)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(300))
        s.check("…and has it again when the app is back", tv.isFirstResponder)
        _ = tv.resignFirstResponder()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(300))
        s.check("…and one whose keyboard had been put away does not", !tv.isFirstResponder)
        _ = tv.becomeFirstResponder()

        // bold on a selection, and again
        put(range(of: "text").location, length: 4)
        bar(.format(.bold))
        await tick()
        s.check("bold wraps the selection", tv.text.contains("see **text** now"))
        bar(.format(.bold))
        await tick()
        s.check("bold again unwraps it", tv.text == original)

        // a heading and back to body
        put(range(of: "see text").location + 2)
        bar(.heading(2))
        await tick()
        s.check("a heading level is set on the line", tv.text.contains("\n## see text now"))
        bar(.heading(nil))
        await tick()
        s.check("body takes it off", tv.text == original)

        // a table after the caret's line, in one undo step
        put(range(of: "see text").location + 2)
        bar(.table)
        await tick()
        let table = MarkdownTable.blank(rows: 2, columns: 2).formatted()
        s.check("the table button makes a table of two rows and columns after the line", tv.text.contains("see text now\n\n" + table))
        tv.undoManager?.undo()
        await tick()
        s.check("undo takes the table away at once", tv.text == original)

        // a block style on a line, and the indent of a list item
        put(range(of: "- two").location + 3)
        bar(.indent(.deeper))
        await tick()
        s.check("indent makes the item a sub-item", tv.text.contains("- one\n  - two") || tv.text.contains("- one\n\t- two"))
        bar(.indent(.shallower))
        await tick()
        s.check("outdent puts it back", tv.text == original)

        // bold asked for at an empty caret waits for what is typed
        put((tv.text as NSString).length)
        type("\n")
        await tick()
        bar(.format(.bold))
        await tick()
        let beforeTyping = tv.text ?? ""
        type("hi")
        await tick()
        s.check("bold at an empty caret writes nothing until something is typed, then writes it inside", beforeTyping.hasSuffix("\n") && tv.text.hasSuffix("\n**hi**"))
        for _ in 1...3 { tv.undoManager?.undo(); await tick() }
        await tick()

        // Backspace at the start of a heading under an empty line moves the heading up, still a heading; at the start of the text it goes up to the title
        let saved = tv.text ?? ""
        func replaceAll(_ text: String, caret: Int) { tv.apply(TextEdit(range: NSRange(location: 0, length: (tv.text as NSString).length), replacement: text, selection: NSRange(location: caret, length: 0)), selection: nil) }
        replaceAll("a\n\n## Title\n", caret: 6)
        await tick()
        backspace()
        s.check("Backspace at the start of a heading takes the empty line above it away and keeps the heading", tv.text == "a\n## Title\n")
        replaceAll("plain first line\n", caret: 0)
        await tick()
        tv.deleteBackward()
        s.check("Backspace at the start of the text goes up to the title, which keeps its name", tv.noteTitleView.isFirstResponder && tv.text == "plain first line\n")
        _ = tv.becomeFirstResponder()
        replaceAll(saved, caret: 0)
        await tick()

        // a tap on a task's checkbox, and on a link (the note is styled again a moment after it is edited)
        try? await Task.sleep(for: .milliseconds(500))
        let state = tv.text ?? ""
        if let point = checkboxPoint(in: tv), case .checkbox? = tv.targetAt?(point) {
            tv.onTap?(.checkbox(lineStart: range(of: "- [ ] task").location))
            s.check("a tap on a checkbox checks the task and leaves the caret", tv.text.contains("- [x] task"))
            tv.onTap?(.checkbox(lineStart: range(of: "- [x] task").location))
        } else { s.check("a point on the checkbox is a checkbox", false) }
        s.check("…and again unchecks it", tv.text.contains("- [ ] task"))
        _ = state
        if let point = linkPoint(in: tv), case .link(let url)? = tv.targetAt?(point) {
            s.check("a tap on a note link is for the link", url.scheme == "noahos-link")
        } else { s.check("a point on the link is a link", false) }
        s.check("a tap on plain text is for the caret", tv.targetAt?(CGPoint(x: 30, y: 4)) == nil)

        // what is typed is saved without anyone asking
        put((tv.text as NSString).length)
        type("saved by itself")
        await tick()
        s.check("autosave writes what was typed", await s.wait(8) { disk() == tv.text })

        // the file changes under a clean note: it is read again; under unsaved typing: the typing stays and the file is not overwritten
        try? Data("# Plan\n\nchanged elsewhere\n".utf8).write(to: file)
        s.check("a note with nothing unsaved shows what changed on disk", await s.wait(10) { tv.text == "# Plan\n\nchanged elsewhere\n" })
        put((tv.text as NSString).length)
        type("mine")
        await tick()
        try? Data("# Plan\n\ntheirs\n".utf8).write(to: file)
        s.check("a change to another line under unsaved typing is merged and saved", await s.wait(10) { tv.text == "# Plan\n\ntheirs\nmine" && disk() == tv.text })
        put((tv.text as NSString).length)
        type("!")
        await tick()
        try? Data("# Plan\n\ntheirs\nmine?".utf8).write(to: file)
        try? await Task.sleep(for: .seconds(5))
        s.check("a change to the same line is not merged: the typing stays, and the file is not overwritten", tv.text.hasSuffix("mine!") && disk() == "# Plan\n\ntheirs\nmine?")
        // the note's own typing is saved when it is left, so what follows starts from a note that is saved
        try? Data("# Plan\n\nsee [[Other]] here\n".utf8).write(to: file)
        _ = await s.wait(10) { tv.text == "# Plan\n\nsee [[Other]] here\n" }

        // typing over the first character of a nested list item (its selection starts at the line, where the hidden indentation and marker are) keeps the marker
        let plan = tv.text ?? ""
        let list = "- a\n\t- item\n"
        tv.apply(TextEdit(range: NSRange(location: 0, length: (plan as NSString).length), replacement: list, selection: NSRange(location: 0, length: 0)), selection: nil)
        let item = (list as NSString).range(of: "\t- item")
        tv.selectedRange = NSRange(location: item.location, length: 4)      // the indentation, the marker, its space and the "i"
        tv.typeAsKeyboard("X")
        s.check("typing over a list item's first character keeps its indentation and marker", tv.text == "- a\n\t- Xtem\n")
        tv.apply(TextEdit(range: NSRange(location: 0, length: (tv.text as NSString).length), replacement: plan, selection: NSRange(location: 0, length: 0)), selection: nil)
        _ = await s.wait(10) { disk() == plan }

        // new notes and folders, rename (with the links to it) and a refused name
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: workspaceRoot.appendingPathComponent(path).path) }
        workspace.newNote(inFolder: "Notes")
        s.check("a new note is made in the folder and opened", await s.wait(10) { exists("Notes/Untitled.md") && workspace.noteSelection == "Notes/Untitled.md" })
        workspace.rename("Notes/Other.md", to: "Another")
        s.check("renaming a note renames its file", await s.wait(10) { exists("Notes/Another.md") && !exists("Notes/Other.md") })
        s.check("…and the links to it follow", await s.wait(10) { disk().contains("[[Another]]") && !disk().contains("[[Other]]") })
        workspace.rename("Notes/Another.md", to: "Bad/Name")
        try? await Task.sleep(for: .seconds(1))
        s.check("a name that is not one is refused, and the note stays", exists("Notes/Another.md") && workspace.errorMessage != nil)
        workspace.errorMessage = nil
        workspace.newFolder(named: "Fresh", inFolder: "")
        s.check("a new folder starts with a note", await s.wait(10) { exists("Fresh/Untitled.md") })
        // a pin is written to the settings as they are on disk now, and taken away again
        var onDisk = WorkspaceState(); onDisk.folderOrder["Notes"] = ["Kept"]
        try? WorkspaceStateFile.save(onDisk, to: workspaceRoot)                       // as if the Mac had written it since the last scan
        workspace.togglePin("Notes/Another.md")
        s.check("pinning writes the pin and keeps what else the file held", await s.wait(10) { WorkspaceStateFile.onDisk(in: workspaceRoot).map { $0.pins == ["Notes/Another.md"] && $0.folderOrder["Notes"] == ["Kept"] } == true && workspace.isPinned("Notes/Another.md") })
        workspace.rename("Notes/Another.md", to: "Renamed")
        s.check("renaming a pinned note takes its pin along, and keeps what else the file held", await s.wait(10) {
            exists("Notes/Renamed.md") && WorkspaceStateFile.onDisk(in: workspaceRoot).map { $0.pins == ["Notes/Renamed.md"] && $0.folderOrder["Notes"] == ["Kept"] } == true && workspace.isPinned("Notes/Renamed.md") })
        workspace.rename("Notes/Renamed.md", to: "Another")
        s.check("…and back", await s.wait(10) { exists("Notes/Another.md") && WorkspaceStateFile.onDisk(in: workspaceRoot)?.pins == ["Notes/Another.md"] && workspace.isPinned("Notes/Another.md") })
        workspace.togglePin("Notes/Another.md")
        s.check("pinning again takes it away", await s.wait(10) { WorkspaceStateFile.onDisk(in: workspaceRoot)?.pins == [] && !workspace.isPinned("Notes/Another.md") })
        // a delete either happens, or is refused and says so (the simulator has no Trash), and never half-happens
        workspace.trash("Notes/Another.md")
        _ = await s.wait(10) { !exists("Notes/Another.md") || workspace.errorMessage != nil }
        s.check("deleting a note removes it, or says why not and leaves it", !exists("Notes/Another.md") || (exists("Notes/Another.md") && workspace.errorMessage != nil))
        workspace.errorMessage = nil
        // a folder's sort is written to the settings as they are on disk now, and the list follows it
        onDisk.pins = []
        try? WorkspaceStateFile.save(onDisk, to: workspaceRoot)
        workspace.setSort(.title, for: workspace.sidebarSelection)
        s.check("sorting writes the folder's sort and keeps what else the file held", await s.wait(10) { WorkspaceStateFile.onDisk(in: workspaceRoot).map { $0.sort(for: workspace.sidebarSelection) == .title && $0.folderOrder["Notes"] == ["Kept"] } == true && workspace.sort(for: workspace.sidebarSelection) == .title })
        s.check("…and the list is in that order", workspace.noteGroups.flatMap(\.notes).map(\.title) == workspace.noteGroups.flatMap(\.notes).map(\.title).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        // the title is edited in place, and leaving it renames the note
        // (the note open is the folder's new one, whose text is empty)
        _ = await s.wait(10) { workspace.noteSelection == "Fresh/Untitled.md" }
        try? await Task.sleep(for: .milliseconds(800))
        guard let open = await find(s, where: { $0.isEmpty }) else { s.check("a note is open", false); s.finish() }
        open.noteTitleView.becomeFirstResponder()
        open.noteTitleView.text = "Retitled"
        open.noteTitleView.resignFirstResponder()
        s.check("leaving a changed title renames the note", await s.wait(10) { exists("Fresh/Retitled.md") && !exists("Fresh/Untitled.md") })
        _ = await s.wait(10) { !workspace.isOperating }
        let reopened = await find(s, where: { _ in true })
        s.check("the note stays open in the same text view through its rename", reopened === open && workspace.noteSelection == "Fresh/Retitled.md")

        // what is typed while a rename is on its way is kept, and saved where the note has gone
        _ = open.becomeFirstResponder()
        open.selectedRange = NSRange(location: (open.text as NSString).length, length: 0)
        open.insertText("before ")
        workspace.rename("Fresh/Retitled.md", to: "Again")
        s.check("the title and the open note change at once, the text is as it was", workspace.index.notesByID["Fresh/Again.md"] != nil && workspace.noteSelection == "Fresh/Again.md" && open.text.hasSuffix("before "))
        open.insertText("during")
        s.check("…and what is typed after goes on in the same note", await s.wait(10) { !workspace.isOperating && exists("Fresh/Again.md") && !exists("Fresh/Retitled.md") })
        s.check("…both are saved in the note where it is now", await s.wait(10) { (try? String(contentsOf: workspaceRoot.appendingPathComponent("Fresh/Again.md"), encoding: .utf8))?.hasSuffix("before during") == true })
        s.finish()
    }

    /// The text view in the window whose text satisfies `matches`, once there is one.
    @MainActor static func find(_ s: Scenario, where matches: (String) -> Bool) async -> NoteUITextView? {
        func search(_ view: UIView) -> NoteUITextView? {
            (view as? NoteUITextView) ?? view.subviews.lazy.compactMap(search).first
        }
        var found: NoteUITextView?
        _ = await s.wait(20) {
            found = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.flatMap { $0 }.lazy.compactMap(search).first
            return found.map { matches($0.text) } == true
        }
        return found
    }

    /// Where the first task's checkbox is, in the text view's coordinates.
    @MainActor private static func checkboxPoint(in tv: NoteUITextView) -> CGPoint? {
        guard let manager = tv.textLayoutManager else { return nil }
        var point: CGPoint?
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            if let fragment = fragment as? PreviewFragment, let box = fragment.checkboxRect {
                point = CGPoint(x: fragment.layoutFragmentFrame.minX + box.midX + tv.textContainerInset.left,
                                y: fragment.layoutFragmentFrame.minY + box.midY + tv.textContainerInset.top)
                return false
            }
            return true
        }
        return point
    }

    /// Where the middle of the first link is, in the text view's coordinates.
    @MainActor private static func linkPoint(in tv: NoteUITextView) -> CGPoint? {
        var found: NSRange?
        tv.textStorage.enumerateAttribute(.link, in: NSRange(location: 0, length: tv.textStorage.length)) { value, range, stop in
            if value != nil { found = range; stop.pointee = true }
        }
        guard let found, let start = tv.position(from: tv.beginningOfDocument, offset: found.location),
              let end = tv.position(from: start, offset: found.length), let range = tv.textRange(from: start, to: end) else { return nil }
        let rect = tv.firstRect(for: range)
        return CGPoint(x: rect.midX, y: rect.midY)
    }
}

extension NoteUITextView {
    /// What the keyboard does for `string`: asks the delegate, and inserts what it lets through, at the caret.
    func typeAsKeyboard(_ string: String) {
        if delegate?.textView?(self, shouldChangeTextIn: selectedRange, replacementText: string) ?? true { insertText(string) }
    }

    /// `typeAsKeyboard`, at the end of the text.
    func typeAtEnd(_ string: String) {
        selectedRange = NSRange(location: (text as NSString).length, length: 0)
        typeAsKeyboard(string)
    }
}

extension Scenario {
    /// Checks and says whether it held.
    func checkNow(_ name: String, _ ok: Bool) -> Bool { check(name, ok); return ok }
}
#endif
