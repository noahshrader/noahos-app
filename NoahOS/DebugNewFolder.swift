#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devNewFolder` (with `-devWorkspace` on a disposable workspace holding `A/Existing.md`) drives New Folder through the question the Mac asks (`Prompt.newFolder`): it names the
    /// parent it is for; confirming it with a name typed makes the folder, which starts with a note, and confirming it with none, or cancelling it, makes nothing.
    func runNewFolderScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(20, { index.notesByID["A/Existing.md"] != nil }) else { s.check("workspace indexed", false); s.finish() }
            func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
            let folders = index.folders.paths.count

            beginNewFolder(in: "")
            s.check("New Folder asks for a name, for the top of the workspace", prompt == .newFolder(parent: "") && promptText.isEmpty)
            promptText = "Fresh"
            if let confirmed = prompt { submit(confirmed) }
            s.check("confirming it with a name makes the folder, which starts with a note", await s.wait(10) { exists("Fresh/Untitled.md") } && prompt == nil)

            beginNewFolder(in: "")
            promptText = "   "
            if let confirmed = prompt { submit(confirmed) }
            try? await Task.sleep(for: .seconds(1))
            s.check("confirming it with no name makes nothing", prompt == nil && index.folders.paths.count == folders + 1)

            beginNewFolder(in: "A")
            s.check("a folder in another folder asks for it", prompt == .newFolder(parent: "A"))
            promptText = "Inner"
            prompt = nil      // Cancel
            try? await Task.sleep(for: .seconds(1))
            s.check("cancelling it makes nothing, whatever was typed", !exists("A/Inner/Untitled.md"))
            s.finish()
        }
    }
}
#endif
