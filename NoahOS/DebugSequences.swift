#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devSequences` (with `-devVault` on a folder that is empty or not there: `BenchVault` makes 240 notes in it) drives the
    /// sequences that `AUDIT-PLAN.md` says Phase 1 changes, through the real store and editor, and prints `SCENARIO` lines to stderr.
    func runSequenceScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = vaultURL, await s.wait(60, { index.notes.count >= 200 && !isIndexing }) else { s.check("the vault was read", false); s.finish() }
            let fm = FileManager.default
            func exists(_ id: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(id).path) }
            @MainActor func listed(_ id: String) -> Bool { noteGroups.contains { $0.notes.contains { $0.id == id } } }
            @MainActor func opened(_ id: String) async -> Bool {
                noteSelection = id
                return await s.wait(10) { editor?.noteID == id && editor?.status == .ready && editor?.textView?.string.isEmpty == false }
            }
            @MainActor func type(_ text: String, at location: Int) {
                guard let editor, let tv = editor.textView else { return }
                tv.undoManager?.beginUndoGrouping(); defer { tv.undoManager?.endUndoGrouping() }
                editor.apply(TextEdit(range: NSRange(location: location, length: 0), replacement: text, selection: NSRange(location: location + text.utf16.count, length: 0)))
            }
            let folder = "Areas/Health"
            sidebarSelection = .folder(folder)
            let inFolder = noteGroups.flatMap(\.notes).map(\.id).filter { !isPinned($0) }
            guard inFolder.count >= 6 else { s.check("the folder has notes to work on", false); s.finish() }

            // rename: the note is open under its new name, and is the same editor, with its caret and its undo
            let a = inFolder[0], renamed = "\(folder)/Sequence renamed.md"
            s.check("the note opened", await opened(a))
            type("KEPT ", at: 3)
            let editorBefore = editor, caretAt = 12
            editor?.textView?.setSelectedRange(NSRange(location: caretAt, length: 0))
            rename(a, to: "Sequence renamed")
            s.check("a rename shows the note under its new name, open", await s.wait(10) { noteSelection == renamed && editor?.noteID == renamed && listed(renamed) })
            @MainActor func holdsTyped() -> Bool {      // the file work is in the background: it follows what is shown
                exists(renamed) && !exists(a) && (try? String(contentsOf: root.appendingPathComponent(renamed), encoding: .utf8))?.contains("KEPT ") == true
            }
            s.check("…and moves the file, with what was typed saved in it", await s.wait(10) { holdsTyped() })
            _ = await s.wait(10) { editor?.status == .ready }
            s.check("a rename keeps the same editor open, with its caret and undo",
                   editor === editorBefore && editor?.textView?.selectedRange() == NSRange(location: caretAt, length: 0) && editor?.textView?.undoManager?.canUndo == true)

            // a scan landing during an operation never leaves the selection (it is what the person is looking at)
            let b = inFolder[1], raced = "\(folder)/Sequence raced.md"
            s.check("the second note opened", await opened(b))
            debugSelectionTrail = []
            rename(b, to: "Sequence raced")
            reload()                                  // what the watcher asks for when the file moves
            _ = await s.wait(10) { noteSelection == raced && editor?.noteID == raced }
            try? await Task.sleep(for: .seconds(2))      // and whatever the scans that follow do
            let trail = debugSelectionTrail ?? []
            debugSelectionTrail = nil
            s.check("it ends on the note under its new name", noteSelection == raced)
            s.check("the selection is never empty on the way there", !trail.contains { $0 == nil })

            // trash: the neighbour is selected (as Apple Notes does), and the note is gone
            sidebarSelection = .folder(folder)
            let rows = noteGroups.flatMap(\.notes).map(\.id)
            let victimIndex = min(2, rows.count - 2), victim = rows[victimIndex]
            s.check("the note to trash opened", await opened(victim))
            let neighbour = rows[victimIndex + 1]
            trash(victim)
            s.check("a trashed note leaves the list and the disk", await s.wait(10) { !listed(victim) && !exists(victim) })
            _ = await s.wait(2) { noteSelection != nil }
            s.check("a trash selects the neighbouring note", noteSelection == neighbour && editor?.noteID == neighbour)

            // move: a note that is still in the list stays open
            sidebarSelection = .allNotes
            let c = inFolder[3], moved = "Archives/2023/" + (c as NSString).lastPathComponent
            s.check("the note to move opened", await opened(c))
            let editorMoved = editor
            moveNote(c, into: "Archives/2023")
            s.check("a move leaves the note open where it stays in the list", await s.wait(10) { noteSelection == moved && index.notesByID[moved] != nil })
            _ = await s.wait(10) { editor?.noteID == moved && editor?.status == .ready }
            s.check("…in the same editor", editor === editorMoved)

            // a note that leaves the list that is shown is closed, and the list stays where it is
            sidebarSelection = .folder(folder)
            let d = noteGroups.flatMap(\.notes).map(\.id).first { $0 != neighbour && !isPinned($0) } ?? ""
            s.check("the note to move out of its folder opened", await opened(d))
            moveNote(d, into: "Archives/2024")
            s.check("a move out of the folder shown closes the note", await s.wait(10) { index.notesByID["Archives/2024/" + (d as NSString).lastPathComponent] != nil && noteSelection == nil })
            s.check("…and the list stays in the folder", sidebarSelection == .folder(folder))

            // a disk that refuses puts back what was shown: the folder is made read-only, so that neither the file move nor the trash can be done
            let refused = inFolder[4]
            let folderURL = root.appendingPathComponent(folder)
            sidebarSelection = .folder(folder)
            s.check("the note the disk will refuse opened", await opened(refused))
            let editorRefused = editor
            try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folderURL.path)
            rename(refused, to: "Sequence refused")
            s.check("a refused rename is told", await s.wait(10) { errorMessage?.contains("could not be renamed") == true })
            s.check("…and the note is back under its name, in the same editor, still open", noteSelection == refused && editor === editorRefused
                    && editor?.noteID == refused && index.notesByID[refused] != nil && index.notesByID["\(folder)/Sequence refused.md"] == nil && listed(refused))
            _ = await s.wait(5) { !isOperating }
            errorMessage = nil
            trash(refused)
            s.check("a refused trash is told", await s.wait(10) { errorMessage?.contains("could not be moved to the Trash") == true })
            s.check("…and the note is back in the list and on the disk", index.notesByID[refused] != nil && listed(refused) && exists(refused))
            errorMessage = nil
            newNote(title: "Sequence made", inFolder: folder)
            s.check("a note is shown open the moment it is made", noteSelection == "\(folder)/Sequence made.md" && index.notesByID["\(folder)/Sequence made.md"] != nil)
            s.check("a refused new note is told", await s.wait(10) { errorMessage?.contains("could not be created") == true })
            s.check("…and is gone again, with nothing left open", index.notesByID["\(folder)/Sequence made.md"] == nil && noteSelection == nil && !exists("\(folder)/Sequence made.md"))
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folderURL.path)
            _ = await s.wait(5) { !isOperating }
            errorMessage = nil

            // operations asked for one after the other are done one after the other, each already shown when it was asked for
            let burst = index.notes.filter { $0.folder == folder && !isPinned($0.id) }.map(\.id)
            guard burst.count >= 3 else { s.check("the folder has notes for three operations", false); s.finish() }
            let (first, second, third) = (burst[0], burst[1], burst[2])
            rename(first, to: "Burst one")
            rename(second, to: "Burst two")
            trash(third)
            s.check("all three are shown at once", index.notesByID["\(folder)/Burst one.md"] != nil && index.notesByID["\(folder)/Burst two.md"] != nil && index.notesByID[third] == nil)
            s.check("…and are then all on the disk", await s.wait(10) { !isOperating && exists("\(folder)/Burst one.md") && exists("\(folder)/Burst two.md") && !exists(first) && !exists(second) && !exists(third) })
            _ = await s.wait(10) { !isIndexing }
            s.check("…and a scan agrees", index.notesByID["\(folder)/Burst one.md"] != nil && index.notesByID["\(folder)/Burst two.md"] != nil && index.notesByID[third] == nil
                    && index.notesByID[first] == nil && index.notesByID[second] == nil)

            // a pin written while a scan is running is not lost to it
            let pin = noteGroups.flatMap(\.notes).map(\.id).first { !isPinned($0) } ?? ""
            reload()
            togglePin(pin)
            _ = await s.wait(10) { !isIndexing }
            try? await Task.sleep(for: .milliseconds(500))
            flushState()
            s.check("a pin made during a scan is still pinned when the scan has landed", isPinned(pin))
            s.check("…and is in the file", (try? VaultStateFile.load(from: root))?.state.pins.contains(pin) == true)
            s.finish()
        }
    }
}
#endif
