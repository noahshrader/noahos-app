#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devNewFolder` (with `-devWorkspace` on a disposable workspace holding `A/Existing.md`) drives New Folder through the real sidebar: a row to name the folder
    /// in is first in the tree with the caret in it; leaving it with a name typed makes the folder, and leaving it with none makes nothing.
    func runNewFolderScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(20, { index.notesByID["A/Existing.md"] != nil }) else { s.check("workspace indexed", false); s.finish() }
            func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
            func fieldEditor() -> NSTextView? { NSApp.windows.lazy.compactMap { $0.firstResponder as? NSTextView }.first { $0.isFieldEditor } }
            func leaveField() { NSApp.windows.forEach { _ = $0.makeFirstResponder(nil) } }
            let folders = index.folders.paths.count

            beginNewFolder(in: "")
            let focused = await s.wait(5) { fieldEditor() != nil }
            s.check("a row to name the folder in is shown, with the caret in it", newFolderParent == "" && focused)
            fieldEditor()?.insertText("Fresh", replacementRange: NSRange(location: 0, length: 0))
            leaveField()
            s.check("leaving it with a name typed makes the folder, which starts with a note", await s.wait(10) { exists("Fresh/Untitled.md") && newFolderParent == nil })

            beginNewFolder(in: "")
            _ = await s.wait(5) { fieldEditor() != nil }
            leaveField()
            try? await Task.sleep(for: .seconds(1))
            s.check("leaving it with no name makes nothing", newFolderParent == nil && index.folders.paths.count == folders + 1)

            beginNewFolder(in: "A")
            let focusedInner = await s.wait(5) { fieldEditor() != nil }
            s.check("a folder is named in another folder's row, which is opened out", newFolderParent == "A" && isFolderExpanded("A") && focusedInner)
            fieldEditor()?.insertText("Inner", replacementRange: NSRange(location: 0, length: 0))
            newFolderParent = nil      // Escape
            leaveField()
            try? await Task.sleep(for: .seconds(1))
            s.check("Escape leaves it unmade, whatever was typed", !exists("A/Inner/Untitled.md") && newFolderParent == nil)
            s.finish()
        }
    }
}
#endif
