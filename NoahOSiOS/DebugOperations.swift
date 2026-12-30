#if DEBUG
import UIKit

/// Debug builds only. `-devPhoneOps` (with `-devWorkspace` on a folder that is empty or not there: `BenchWorkspace` makes 2,000 notes in it, so that a scan takes long enough to race) drives the
/// phone's operations through the real `PhoneWorkspace` while scans race them, prints `SCENARIO` lines to stderr, and exits. A check that fails
/// today for a finding `AUDIT-PLAN.md` names (C3) is an `openIssue`: see `Scenario.openIssue`.
enum PhoneOperationScenario {
    @MainActor static func run(workspace: PhoneWorkspace, workspaceRoot root: URL) async {
        let s = Scenario()
        guard await s.wait(60, { workspace.index.notes.count >= 1500 && !workspace.isIndexing }) else { s.check("the workspace was read", false); s.finish() }
        let fm = FileManager.default
        func exists(_ id: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(id).path) }
        /// What the person waits for: the time from the action until the screen shows its result (in a Debug build in the simulator, so for comparing before and after).
        func timed(_ name: String, _ action: () -> Void, until shown: () -> Bool) async {
            let start = ContinuousClock.now
            action()
            while !shown() { try? await Task.sleep(for: .milliseconds(1)) }
            let time = ContinuousClock.now - start
            FileHandle.standardError.write(Data("SCENARIO BENCH \(name): \(String(format: "%.1f", Double(time.components.attoseconds) / 1e15)) ms\n".utf8))
        }
        let folder = "Areas/Health"
        workspace.sidebarSelection = .folder(folder)
        let ids = workspace.noteGroups.flatMap(\.notes).map(\.id).filter { !workspace.isPinned($0) }
        guard ids.count >= 4 else { s.check("the folder has notes to work on", false); s.finish() }

        // C1: waiting for the index to have what is on disk is not ended by a newer scan replacing the one waited for
        let outside = "\(folder)/Made outside.md"
        try? Data("# Made outside\n".utf8).write(to: root.appendingPathComponent(outside))
        let waiter = Task { @MainActor in
            await workspace.refreshIndex()
            return workspace.index.notesByID[outside] != nil
        }
        await Task.yield()
        workspace.reload()                           // what the watcher asks for when a file changes
        s.check("refreshIndex returns when the index has the change, though a newer scan replaced the one it waited for", await waiter.value)
        _ = await s.wait(10) { !workspace.isIndexing }

        // rename: shown at once, as the Mac shows it, whatever scans are asked for meanwhile, and the file follows
        let a = ids[0], renamed = "\(folder)/Phone renamed.md"
        workspace.noteSelection = a
        await timed("rename a note", { workspace.rename(a, to: "Phone renamed") }, until: { workspace.noteSelection == renamed && workspace.index.notesByID[renamed] != nil })
        s.check("a rename shows at once: the note is open under its new name before the file has moved", workspace.noteSelection == renamed && workspace.index.notesByID[renamed] != nil && workspace.index.notesByID[a] == nil && exists(a))
        workspace.reload(priority: .utility)         // held back while the disk is half way
        s.check("…and a scan asked for meanwhile does not undo it", workspace.noteSelection == renamed && workspace.index.notesByID[renamed] != nil)
        s.check("…and the file moved", await s.wait(10) { !workspace.isOperating && exists(renamed) && !exists(a) })
        _ = await s.wait(10) { !workspace.isIndexing }
        s.check("…and the scan that follows has it as it was shown", workspace.noteSelection == renamed && workspace.index.notesByID[renamed] != nil)

        // move (C2): a note that is still in the list stays open; one that leaves the list shown is closed; both at once
        workspace.sidebarSelection = .allNotes
        let b = ids[1], moved = "Archives/2023/" + (b as NSString).lastPathComponent
        workspace.noteSelection = b
        await timed("move a note", { workspace.moveNote(b, into: "Archives/2023") }, until: { workspace.noteSelection == moved && workspace.index.notesByID[moved] != nil })
        s.check("a move shows at once and leaves the note open where it stays in the list", workspace.noteSelection == moved && workspace.index.notesByID[moved] != nil && exists(b))
        s.check("…and the file moved", await s.wait(10) { !workspace.isOperating && exists(moved) && !exists(b) })
        workspace.sidebarSelection = .folder(folder)
        let c = ids[2]
        workspace.noteSelection = c
        workspace.moveNote(c, into: "Archives/2024")
        let movedC = "Archives/2024/" + (c as NSString).lastPathComponent
        s.check("a move out of the folder shown closes the note at once", workspace.index.notesByID[movedC] != nil && workspace.noteSelection == nil)
        s.check("…and the file moved", await s.wait(10) { !workspace.isOperating && exists(movedC) && !exists(c) })

        // delete: gone from the list at once; the simulator has no Trash, so the disk may refuse, and then it is back and the person is told
        let d = ids[4]
        workspace.noteSelection = d
        await timed("delete a note", { workspace.trash(d) }, until: { workspace.index.notesByID[d] == nil })
        s.check("a delete shows at once: the note is gone from the index and not selected", workspace.index.notesByID[d] == nil && workspace.noteSelection == nil && !workspace.noteGroups.flatMap(\.notes).contains { $0.id == d })
        _ = await s.wait(10) { !workspace.isOperating }
        s.check("…and then it is gone from the disk, or it is back and the person was told", (!exists(d) && workspace.index.notesByID[d] == nil) || (exists(d) && workspace.index.notesByID[d] != nil && workspace.errorMessage != nil))
        workspace.errorMessage = nil

        // a new note: in the list and open at once, its file made behind it
        workspace.noteSelection = nil
        await timed("make a new note", { workspace.newNote(inFolder: folder) }, until: { workspace.noteSelection.map { workspace.index.notesByID[$0] != nil } == true })
        let made = workspace.noteSelection
        s.check("a new note is in the list and open at once, before its file is made", made != nil && made.map { workspace.index.notesByID[$0] != nil && !exists($0) } == true)
        s.check("…and its file is made", await s.wait(10) { !workspace.isOperating && made.map(exists) == true })

        // settings: shown at once, and written
        let sorted = workspace.sort(for: .folder(folder)) == .title ? NoteSort.modified : NoteSort.title
        await timed("sort a folder", { workspace.setSort(sorted, for: .folder(folder)) }, until: { workspace.sort(for: .folder(folder)) == sorted })
        s.check("a sort shows at once", workspace.sort(for: .folder(folder)) == sorted)
        let fold = ids[5]
        workspace.setFolds(["Heading"], in: fold)
        s.check("a fold is kept at once", workspace.state.foldedHeadings(in: fold) == ["Heading"])
        let early = ids[6]
        await timed("pin a note", { workspace.togglePin(early) }, until: { workspace.isPinned(early) })
        s.check("a pin shows at once, in the pinned part of the list", workspace.isPinned(early) && workspace.noteGroups.first?.notes.contains { $0.id == early } == true)
        workspace.settings.flush()
        let written = WorkspaceStateFile.onDisk(in: root)
        s.check("…and all three are in the file", written?.sort(for: .folder(folder)) == sorted && written?.foldedHeadings(in: fold) == ["Heading"] && written?.pins.contains(early) == true)
        workspace.togglePin(early)

        // B5: a folder renamed while a note in it is open and typed in: the screen stays, and what is typed, before and during, is saved in the new place
        if let note = workspace.index.notes.first(where: { $0.folder == "Meetings" }) {
            workspace.sidebarSelection = .folder("Meetings")
            workspace.noteSelection = note.id
            if let tv = await EditScenario.find(s, where: { $0.contains("# \(note.title)") }) {
                let renamedNote = "Meetings Renamed/" + (note.id as NSString).lastPathComponent
                _ = await s.wait(10) { !workspace.isOperating }      // the blank note made above was let go of, and is being thrown away
                tv.typeAtEnd(" typed before ")
                workspace.renameFolder("Meetings", to: "Meetings Renamed")
                _ = await s.wait(20) { !exists(note.id) }      // the files have moved, and the scan that shows them there has not landed: what is typed now is typed while the folder moves
                tv.typeAtEnd("and during")
                s.check("a folder renamed under an open note shows at once", workspace.pendingFolderMove != nil)
                s.check("…the files move, and the note is open under its new name", await s.wait(20) { workspace.pendingFolderMove == nil && !workspace.isOperating && exists(renamedNote) && !exists(note.id) } && workspace.noteSelection == renamedNote)
                s.check("…and what was typed before and during is saved in the note where it is now, not as a copy",
                        await s.wait(10) { (try? String(contentsOf: root.appendingPathComponent(renamedNote), encoding: .utf8))?.hasSuffix(" typed before and during") == true }
                        && !fm.fileExists(atPath: root.appendingPathComponent("Meetings").path))
                s.check("…in the same text view", await EditScenario.find(s, where: { $0.contains("# \(note.title)") }) === tv)
            } else { s.check("the note in the folder opened", false) }
            workspace.noteSelection = nil
        }

        // a folder renamed or moved shows its new place at once, and what the settings hold for it follows
        func nodes(_ tree: [FolderNode]) -> [FolderNode] { tree.flatMap { [$0] + nodes($0.children ?? []) } }
        let renaming = { nodes(workspace.folderTree).contains { $0.name == "Twenty24" } }
        await timed("rename a folder", { workspace.renameFolder("Archives/2024", to: "Twenty24") }, until: renaming)
        s.check("a folder rename shows at once under its new name, in its place", workspace.pendingFolderMove != nil && nodes(workspace.folderTree).contains { $0.id == "Archives/2024" && $0.name == "Twenty24" })
        workspace.reload(priority: .utility)
        s.check("…and is on the disk when it is done", await s.wait(20) { workspace.pendingFolderMove == nil && !workspace.isOperating && exists("Archives/Twenty24") && !exists("Archives/2024") })
        _ = await s.wait(10) { !workspace.isIndexing }
        s.check("…and the index has it", workspace.folderTree.paths.contains("Archives/Twenty24") && !workspace.folderTree.paths.contains("Archives/2024"))
        workspace.moveFolder("Archives/Twenty24", into: "Projects")
        s.check("a folder move shows at once in its new place", workspace.pendingFolderMove != nil && workspace.folderTree.paths.contains("Projects/Twenty24"))
        s.check("…and is on the disk when it is done", await s.wait(20) { workspace.pendingFolderMove == nil && !workspace.isOperating && exists("Projects/Twenty24") && !exists("Archives/Twenty24") })

        // a refused change is shown as an alert wherever the person is, and goes when it is answered
        func presentedAlert() -> UIAlertController? {
            var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
            while let next = top?.presentedViewController { top = next }
            return top as? UIAlertController
        }
        workspace.renameFolder("Projects/Twenty24", to: "a/b")
        s.check("a rename the workspace refuses sets the message", workspace.errorMessage != nil && workspace.pendingFolderMove == nil)
        s.check("…and it is shown as an alert", await s.wait(5) { presentedAlert()?.title == "Couldn’t Finish That" && presentedAlert()?.message == workspace.errorMessage })
        workspace.errorMessage = nil
        s.check("…which goes when the message is cleared", await s.wait(5) { presentedAlert() == nil })

        // C3: a pin made while a scan is running is not undone by the scan landing
        let pin = ids[3]
        workspace.reload()
        try? await Task.sleep(for: .milliseconds(30))      // the scan has read the settings by now, and is still reading the notes
        workspace.togglePin(pin)
        _ = await s.wait(10) { !workspace.isIndexing }
        try? await Task.sleep(for: .milliseconds(500))
        s.check("a pin made during a scan is still pinned when the scan has landed", workspace.isPinned(pin))
        workspace.settings.flush()
        s.check("…and is in the file", WorkspaceStateFile.onDisk(in: root)?.pins.contains(pin) == true)

        // G: a scan that finds nothing new redraws nothing, and a foreground return after a moment costs no scan
        final class Flag { var set = false }
        let touched = Flag()
        _ = await s.wait(10) { !workspace.isIndexing }
        withObservationTracking { _ = workspace.index } onChange: { touched.set = true }
        let scans = workspace.scansStarted
        workspace.reload()
        s.check("a scan was made", workspace.scansStarted == scans + 1)
        _ = await s.wait(30) { !workspace.isIndexing }
        try? await Task.sleep(for: .milliseconds(300))
        s.check("a scan that finds nothing new does not touch the index", !touched.set)
        let center = NotificationCenter.default
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)      // as at launch: its own scan is on its way
        try? await Task.sleep(for: .milliseconds(300))
        s.check("coming forward with no stay away costs no scan", workspace.scansStarted == scans + 1)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(300))
        s.check("…nor after a moment away", workspace.scansStarted == scans + 1)
        workspace.briefAbsence = 0.05
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(100))
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        s.check("a stay longer than that is scanned for what changed meanwhile", await s.wait(5) { workspace.scansStarted == scans + 2 })
        _ = await s.wait(30) { !workspace.isIndexing }

        // C3, the other way: what another device writes to the file reaches the phone, and does not undo what it has not written yet
        var other = WorkspaceStateFile.onDisk(in: root) ?? WorkspaceState()
        other.togglePin(ids[7])
        try? WorkspaceStateFile.save(other, to: root)
        workspace.settings.refresh()
        s.check("a pin another device wrote is taken up", await s.wait(10) { workspace.isPinned(ids[7]) })
        s.finish()
    }
}
#endif
