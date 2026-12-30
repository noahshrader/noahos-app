#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devFolderTrail` (with `-devWorkspace` on a disposable workspace, inside the app's container, holding forty notes in `Notes` and a hundred and twenty in `Notes/Sub` (a list taller than the one left, which keeps the scroll offset it was left at unless it is put at the top), `Notes/Sub/Deep/d1.md`
    /// and `Other/o.md`) opens `Notes`, scrolls its list to the bottom and clicks the folder listed there, as a person does: the list that opens must be at its top, with a back button to
    /// the folder it was opened from, and again for the folder inside it; going back goes through them one at a time; a folder chosen another way (the sidebar's) has no way back.
    func runFolderTrailScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notesByID["Notes/Sub/Deep/d1.md"] != nil && index.notesByID["Other/o.md"] != nil }) else { s.check("the workspace was read", false); s.finish() }
            func settle() async { try? await Task.sleep(for: .milliseconds(700)) }
            choose(.folder("Notes")); await settle()
            guard let list = Self.noteListOutline(), let scroll = list.enclosingScrollView, let window = list.window else { s.check("found the note list", false); s.finish() }
            NSApp.activate(); window.makeKeyAndOrderFront(nil)
            _ = await s.wait(3) { NSApp.isActive && window.isKeyWindow }
            func isAtTop() -> Bool { abs(scroll.contentView.bounds.origin.y + scroll.contentInsets.top) < 2 }
            @MainActor func scrollToBottom() async { list.scrollRowToVisible(list.numberOfRows - 1); await settle() }
            @MainActor func clickLastRow() async {
                let rect = list.convert(list.rect(ofRow: list.numberOfRows - 1), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.minX + 60, y: rect.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
                await settle()
            }
            await scrollToBottom()
            s.check("the list was scrolled down to the folder at its bottom", !isAtTop())
            await clickLastRow(); await clickLastRow()      // the first may only bring the app to the front
            s.check("a click on the folder opens it (\(String(describing: sidebarSelection)))", sidebarSelection == .folder("Notes/Sub"))
            if let name = LaunchArguments.value(after: "-devPicture") { window.writeDebugPicture(named: name) }
            s.check("…with its list at the top, not left where the one before was scrolled to", isAtTop())
            s.check("…and a back button to the folder it was opened from", folderBackTarget == .folder("Notes"))

            await scrollToBottom()
            await clickLastRow()
            s.check("the folder inside it opens (\(String(describing: sidebarSelection)))", sidebarSelection == .folder("Notes/Sub/Deep"))
            s.check("…with its list at the top and a back button to the folder before", isAtTop() && folderBackTarget == .folder("Notes/Sub"))

            goBackInFolders(); await settle()
            s.check("back goes to the folder before, not to the first", sidebarSelection == .folder("Notes/Sub") && folderBackTarget == .folder("Notes"))
            goBackInFolders(); await settle()
            s.check("back again goes to the first, which has no way back", sidebarSelection == .folder("Notes") && folderBackTarget == nil && isAtTop())

            openChildFolder("Notes/Sub"); await settle()
            choose(.folder("Other")); await settle()
            s.check("a folder chosen another way has no way back", folderBackTarget == nil)
            s.finish()
        }
    }
}
#endif
