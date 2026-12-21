#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devWindows` (with `-devVault` on a disposable vault holding `Notes/A.md` and `Notes/B.md`) checks the
    /// notes that are open in windows of their own: a note has one window, each is saved with the others, a window follows its note
    /// when it is renamed and when its folder is moved, and closes when its note is trashed.
    func runWindowScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notesByID["Notes/A.md"] != nil && index.notesByID["Notes/B.md"] != nil }) else { s.check("the vault was read", false); s.finish() }
            guard let a = windowToken(for: "Notes/A.md"), let b = windowToken(for: "Notes/B.md") else { s.check("a window is made for a note", false); s.finish() }
            s.check("a note has one window", windowToken(for: "Notes/A.md") == a && a != b && windowEditors.count == 2)
            s.check("its editor loads the note", await s.wait(5) { windowEditors[a]?.status == .ready })
            s.check("every editor is counted: the two windows' and the main window's, which opened its folder's first note", openEditors.count == 3 && editor != nil)

            rename("Notes/A.md", to: "Renamed")
            s.check("a renamed note's window follows it", await s.wait(5) { windowEditors[a]?.noteID == "Notes/Renamed.md" })
            s.check("…with its editor loaded from the new file", await s.wait(5) { windowEditors[a]?.status == .ready })
            s.check("…and the other window is as it was", windowEditors[b]?.noteID == "Notes/B.md")

            await noteOperations.settled()               // a folder is not moved while a note is
            try? FileManager.default.createDirectory(at: vaultURL!.appendingPathComponent("Archive"), withIntermediateDirectories: true)     // the folder to move into
            moveFolder("Notes", into: "Archive")
            s.check("a moved folder's notes' windows follow them", await s.wait(5) { windowEditors[a]?.noteID == "Archive/Notes/Renamed.md" && windowEditors[b]?.noteID == "Archive/Notes/B.md" })

            _ = await s.wait(5) { pendingFolderMove == nil }
            trash("Archive/Notes/B.md")
            s.check("a trashed note's window is closed", await s.wait(5) { windowEditors[b] == nil && windowEditors[a] != nil })
            closeWindow(a)
            s.check("a closed window lets go of its editor", windowEditors.isEmpty)
            s.finish()
        }
    }
}
#endif
