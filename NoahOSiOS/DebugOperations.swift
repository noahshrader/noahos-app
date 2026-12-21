#if DEBUG
import Foundation

/// Debug builds only. `-devPhoneOps` (with `-devVault` on a folder that is empty or not there: `BenchVault` makes 2,000 notes in it, so that a scan takes long enough to race) drives the
/// phone's operations through the real `PhoneVault` while scans race them, prints `SCENARIO` lines to stderr, and exits. A check that fails
/// today for a finding `AUDIT-PLAN.md` names (C3) is an `openIssue`: see `Scenario.openIssue`.
enum PhoneOperationScenario {
    @MainActor static func run(vault: PhoneVault, vaultRoot root: URL) async {
        let s = Scenario()
        guard await s.wait(60, { vault.index.notes.count >= 1500 && !vault.isScanning }) else { s.check("the vault was read", false); s.finish() }
        let fm = FileManager.default
        func exists(_ id: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(id).path) }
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
        vault.rescan()                           // what the watcher asks for when a file changes
        s.check("refreshIndex returns when the index has the change, though a newer scan replaced the one it waited for", await waiter.value)
        _ = await s.wait(10) { !vault.isScanning }

        // rename: the note is open under its new name, whatever scans land meanwhile
        let a = ids[0], renamed = "\(folder)/Phone renamed.md"
        vault.noteSelection = a
        vault.rename(a, to: "Phone renamed")
        vault.rescan(priority: .utility)
        s.check("a rename ends with the note open under its new name", await s.wait(10) { vault.noteSelection == renamed && vault.index.notesByID[renamed] != nil })
        s.check("…and the file moved", exists(renamed) && !exists(a))

        // move: a note that is still in the list stays open; one that leaves the list shown is closed
        vault.sidebarSelection = .allNotes
        let b = ids[1], moved = "Archives/2023/" + (b as NSString).lastPathComponent
        vault.noteSelection = b
        vault.moveNote(b, into: "Archives/2023")
        s.check("a move leaves the note open where it stays in the list", await s.wait(10) { vault.noteSelection == moved && vault.index.notesByID[moved] != nil })
        vault.sidebarSelection = .folder(folder)
        let c = ids[2]
        vault.noteSelection = c
        vault.moveNote(c, into: "Archives/2024")
        s.check("a move out of the folder shown closes the note", await s.wait(10) { vault.index.notesByID["Archives/2024/" + (c as NSString).lastPathComponent] != nil && vault.noteSelection == nil })

        // C3: a pin written while a scan is running is not undone by the scan landing
        let pin = ids[3]
        vault.rescan()
        try? await Task.sleep(for: .milliseconds(30))      // the scan has read the settings by now, and is still reading the notes
        vault.togglePin(pin)
        _ = await s.wait(10) { !vault.isScanning }
        try? await Task.sleep(for: .milliseconds(500))
        s.openIssue("a pin made during a scan is still pinned when the scan has landed", plan: "C3", vault.isPinned(pin))
        s.check("…and is in the file", (try? VaultStateFile.load(from: root))?.state.pins.contains(pin) == true)
        s.finish()
    }
}
#endif
