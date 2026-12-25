#if DEBUG
import UIKit

/// Debug builds only. `-devPhoneOps` (with `-devVault` on a folder that is empty or not there: `BenchVault` makes 2,000 notes in it, so that a scan takes long enough to race) drives the
/// phone's operations through the real `PhoneVault` while scans race them, prints `SCENARIO` lines to stderr, and exits. A check that fails
/// today for a finding `AUDIT-PLAN.md` names (C3) is an `openIssue`: see `Scenario.openIssue`.
enum PhoneOperationScenario {
    @MainActor static func run(vault: PhoneVault, vaultRoot root: URL) async {
        let s = Scenario()
        guard await s.wait(60, { vault.index.notes.count >= 1500 && !vault.isIndexing }) else { s.check("the vault was read", false); s.finish() }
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
        vault.sidebarSelection = .folder(folder)
        let ids = vault.noteGroups.flatMap(\.notes).map(\.id).filter { !vault.isPinned($0) }
        guard ids.count >= 4 else { s.check("the folder has notes to work on", false); s.finish() }

        // C1: waiting for the index to have what is on disk is not ended by a newer scan replacing the one waited for
        let outside = "\(folder)/Made outside.md"
        try? Data("# Made outside\n".utf8).write(to: root.appendingPathComponent(outside))
        let waiter = Task { @MainActor in
            await vault.refreshIndex()
            return vault.index.notesByID[outside] != nil
        }
        await Task.yield()
        vault.reload()                           // what the watcher asks for when a file changes
        s.check("refreshIndex returns when the index has the change, though a newer scan replaced the one it waited for", await waiter.value)
        _ = await s.wait(10) { !vault.isIndexing }

        // rename: shown at once, as the Mac shows it, whatever scans are asked for meanwhile, and the file follows
        let a = ids[0], renamed = "\(folder)/Phone renamed.md"
        vault.noteSelection = a
        await timed("rename a note", { vault.rename(a, to: "Phone renamed") }, until: { vault.noteSelection == renamed && vault.index.notesByID[renamed] != nil })
        s.check("a rename shows at once: the note is open under its new name before the file has moved", vault.noteSelection == renamed && vault.index.notesByID[renamed] != nil && vault.index.notesByID[a] == nil && exists(a))
        vault.reload(priority: .utility)         // held back while the disk is half way
        s.check("…and a scan asked for meanwhile does not undo it", vault.noteSelection == renamed && vault.index.notesByID[renamed] != nil)
        s.check("…and the file moved", await s.wait(10) { !vault.isOperating && exists(renamed) && !exists(a) })
        _ = await s.wait(10) { !vault.isIndexing }
        s.check("…and the scan that follows has it as it was shown", vault.noteSelection == renamed && vault.index.notesByID[renamed] != nil)

        // move (C2): a note that is still in the list stays open; one that leaves the list shown is closed; both at once
        vault.sidebarSelection = .allNotes
        let b = ids[1], moved = "Archives/2023/" + (b as NSString).lastPathComponent
        vault.noteSelection = b
        await timed("move a note", { vault.moveNote(b, into: "Archives/2023") }, until: { vault.noteSelection == moved && vault.index.notesByID[moved] != nil })
        s.check("a move shows at once and leaves the note open where it stays in the list", vault.noteSelection == moved && vault.index.notesByID[moved] != nil && exists(b))
        s.check("…and the file moved", await s.wait(10) { !vault.isOperating && exists(moved) && !exists(b) })
        vault.sidebarSelection = .folder(folder)
        let c = ids[2]
        vault.noteSelection = c
        vault.moveNote(c, into: "Archives/2024")
        let movedC = "Archives/2024/" + (c as NSString).lastPathComponent
        s.check("a move out of the folder shown closes the note at once", vault.index.notesByID[movedC] != nil && vault.noteSelection == nil)
        s.check("…and the file moved", await s.wait(10) { !vault.isOperating && exists(movedC) && !exists(c) })

        // delete: gone from the list at once; the simulator has no Trash, so the disk may refuse, and then it is back and the person is told
        let d = ids[4]
        vault.noteSelection = d
        await timed("delete a note", { vault.trash(d) }, until: { vault.index.notesByID[d] == nil })
        s.check("a delete shows at once: the note is gone from the index and not selected", vault.index.notesByID[d] == nil && vault.noteSelection == nil && !vault.noteGroups.flatMap(\.notes).contains { $0.id == d })
        _ = await s.wait(10) { !vault.isOperating }
        s.check("…and then it is gone from the disk, or it is back and the person was told", (!exists(d) && vault.index.notesByID[d] == nil) || (exists(d) && vault.index.notesByID[d] != nil && vault.errorMessage != nil))
        vault.errorMessage = nil

        // a new note: in the list and open at once, its file made behind it
        vault.noteSelection = nil
        await timed("make a new note", { vault.newNote(inFolder: folder) }, until: { vault.noteSelection.map { vault.index.notesByID[$0] != nil } == true })
        let made = vault.noteSelection
        s.check("a new note is in the list and open at once, before its file is made", made != nil && made.map { vault.index.notesByID[$0] != nil && !exists($0) } == true)
        s.check("…and its file is made", await s.wait(10) { !vault.isOperating && made.map(exists) == true })

        // settings: shown at once, and written
        let sorted = vault.sort(for: .folder(folder)) == .title ? NoteSort.modified : NoteSort.title
        await timed("sort a folder", { vault.setSort(sorted, for: .folder(folder)) }, until: { vault.sort(for: .folder(folder)) == sorted })
        s.check("a sort shows at once", vault.sort(for: .folder(folder)) == sorted)
        let fold = ids[5]
        vault.setFolds(["Heading"], in: fold)
        s.check("a fold is kept at once", vault.state.foldedHeadings(in: fold) == ["Heading"])
        let early = ids[6]
        await timed("pin a note", { vault.togglePin(early) }, until: { vault.isPinned(early) })
        s.check("a pin shows at once, in the pinned part of the list", vault.isPinned(early) && vault.noteGroups.first?.notes.contains { $0.id == early } == true)
        vault.settings.flush()
        let written = VaultStateFile.onDisk(in: root)
        s.check("…and all three are in the file", written?.sort(for: .folder(folder)) == sorted && written?.foldedHeadings(in: fold) == ["Heading"] && written?.pins.contains(early) == true)
        vault.togglePin(early)

        // B5: a folder renamed while a note in it is open and typed in: the screen stays, and what is typed, before and during, is saved in the new place
        if let note = vault.index.notes.first(where: { $0.folder == "Meetings" }) {
            vault.sidebarSelection = .folder("Meetings")
            vault.noteSelection = note.id
            if let tv = await EditScenario.find(s, where: { $0.contains("# \(note.title)") }) {
                let renamedNote = "Meetings Renamed/" + (note.id as NSString).lastPathComponent
                _ = await s.wait(10) { !vault.isOperating }      // the blank note made above was let go of, and is being thrown away
                tv.typeAtEnd(" typed before ")
                vault.renameFolder("Meetings", to: "Meetings Renamed")
                _ = await s.wait(20) { !exists(note.id) }      // the files have moved, and the scan that shows them there has not landed: what is typed now is typed while the folder moves
                tv.typeAtEnd("and during")
                s.check("a folder renamed under an open note shows at once", vault.pendingFolderMove != nil)
                s.check("…the files move, and the note is open under its new name", await s.wait(20) { vault.pendingFolderMove == nil && !vault.isOperating && exists(renamedNote) && !exists(note.id) } && vault.noteSelection == renamedNote)
                s.check("…and what was typed before and during is saved in the note where it is now, not as a copy",
                        await s.wait(10) { (try? String(contentsOf: root.appendingPathComponent(renamedNote), encoding: .utf8))?.hasSuffix(" typed before and during") == true }
                        && !fm.fileExists(atPath: root.appendingPathComponent("Meetings").path))
                s.check("…in the same text view", await EditScenario.find(s, where: { $0.contains("# \(note.title)") }) === tv)
            } else { s.check("the note in the folder opened", false) }
            vault.noteSelection = nil
        }

        // a folder renamed or moved shows its new place at once, and what the settings hold for it follows
        func nodes(_ tree: [FolderNode]) -> [FolderNode] { tree.flatMap { [$0] + nodes($0.children ?? []) } }
        let renaming = { nodes(vault.folderTree).contains { $0.name == "Twenty24" } }
        await timed("rename a folder", { vault.renameFolder("Archives/2024", to: "Twenty24") }, until: renaming)
        s.check("a folder rename shows at once under its new name, in its place", vault.pendingFolderMove != nil && nodes(vault.folderTree).contains { $0.id == "Archives/2024" && $0.name == "Twenty24" })
        vault.reload(priority: .utility)
        s.check("…and is on the disk when it is done", await s.wait(20) { vault.pendingFolderMove == nil && !vault.isOperating && exists("Archives/Twenty24") && !exists("Archives/2024") })
        _ = await s.wait(10) { !vault.isIndexing }
        s.check("…and the index has it", vault.folderTree.paths.contains("Archives/Twenty24") && !vault.folderTree.paths.contains("Archives/2024"))
        vault.moveFolder("Archives/Twenty24", into: "Projects")
        s.check("a folder move shows at once in its new place", vault.pendingFolderMove != nil && vault.folderTree.paths.contains("Projects/Twenty24"))
        s.check("…and is on the disk when it is done", await s.wait(20) { vault.pendingFolderMove == nil && !vault.isOperating && exists("Projects/Twenty24") && !exists("Archives/Twenty24") })

        // a refused change is shown as an alert wherever the person is, and goes when it is answered
        func presentedAlert() -> UIAlertController? {
            var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
            while let next = top?.presentedViewController { top = next }
            return top as? UIAlertController
        }
        vault.renameFolder("Projects/Twenty24", to: "a/b")
        s.check("a rename the vault refuses sets the message", vault.errorMessage != nil && vault.pendingFolderMove == nil)
        s.check("…and it is shown as an alert", await s.wait(5) { presentedAlert()?.title == "Couldn’t Finish That" && presentedAlert()?.message == vault.errorMessage })
        vault.errorMessage = nil
        s.check("…which goes when the message is cleared", await s.wait(5) { presentedAlert() == nil })

        // C3: a pin made while a scan is running is not undone by the scan landing
        let pin = ids[3]
        vault.reload()
        try? await Task.sleep(for: .milliseconds(30))      // the scan has read the settings by now, and is still reading the notes
        vault.togglePin(pin)
        _ = await s.wait(10) { !vault.isIndexing }
        try? await Task.sleep(for: .milliseconds(500))
        s.check("a pin made during a scan is still pinned when the scan has landed", vault.isPinned(pin))
        vault.settings.flush()
        s.check("…and is in the file", VaultStateFile.onDisk(in: root)?.pins.contains(pin) == true)

        // G: a scan that finds nothing new redraws nothing, and a foreground return after a moment costs no scan
        final class Flag { var set = false }
        let touched = Flag()
        _ = await s.wait(10) { !vault.isIndexing }
        withObservationTracking { _ = vault.index } onChange: { touched.set = true }
        let scans = vault.scansStarted
        vault.reload()
        s.check("a scan was made", vault.scansStarted == scans + 1)
        _ = await s.wait(30) { !vault.isIndexing }
        try? await Task.sleep(for: .milliseconds(300))
        s.check("a scan that finds nothing new does not touch the index", !touched.set)
        let center = NotificationCenter.default
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)      // as at launch: its own scan is on its way
        try? await Task.sleep(for: .milliseconds(300))
        s.check("coming forward with no stay away costs no scan", vault.scansStarted == scans + 1)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(300))
        s.check("…nor after a moment away", vault.scansStarted == scans + 1)
        vault.briefAbsence = 0.05
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(100))
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        s.check("a stay longer than that is scanned for what changed meanwhile", await s.wait(5) { vault.scansStarted == scans + 2 })
        _ = await s.wait(30) { !vault.isIndexing }

        // C3, the other way: what another device writes to the file reaches the phone, and does not undo what it has not written yet
        var other = VaultStateFile.onDisk(in: root) ?? VaultState()
        other.togglePin(ids[7])
        try? VaultStateFile.save(other, to: root)
        vault.settings.refresh()
        s.check("a pin another device wrote is taken up", await s.wait(10) { vault.isPinned(ids[7]) })
        s.finish()
    }
}
#endif
