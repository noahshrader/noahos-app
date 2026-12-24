#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devFolderRowClick` (with `-devVault` on a disposable vault, inside the app's container, holding `Notes/A.md` and `Notes/Sub/b.md`) clicks the
    /// folder `Sub`, listed under the notes of `Notes`, as a person does: at the edge of its row, outside its button, which must not open the folder as a note (a folder's row was
    /// once chosen by its id, the folder's path), and on its name, which opens the folder.
    func runFolderRowClickScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notesByID["Notes/A.md"] != nil && index.notesByID["Notes/Sub/b.md"] != nil }) else { s.check("the vault was read", false); s.finish() }
            sidebarSelection = .folder("Notes")
            _ = await s.wait(5) { noteGroups.flatMap(\.notes).count == 1 }
            try? await Task.sleep(for: .seconds(1))
            let outlines = NSApp.windows.compactMap { $0.contentView }.flatMap(Self.outlineViews(in:))
            guard let list = outlines.max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }), let window = list.window, list.numberOfRows > 0 else {
                s.check("found the note list's outline view", false); s.finish()
            }
            NSApp.activate(); window.makeKeyAndOrderFront(nil)
            _ = await s.wait(3) { NSApp.isActive && window.isKeyWindow }
            /// A click on the folder's row (the list's last), `x` in from its edge.
            @MainActor func clickFolderRow(at x: CGFloat) {
                let rect = list.convert(list.rect(ofRow: list.numberOfRows - 1), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.minX + x, y: rect.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
            }
            // at the row's very edge, outside its button: the list's own click, which once chose the row by its id (the folder's path) and opened that as a note
            clickFolderRow(at: 6); clickFolderRow(at: 6)      // the first may only bring the app to the front
            try? await Task.sleep(for: .seconds(1))
            s.check("a click at the edge of a folder's row does not open the folder as a note (open: \(noteSelection ?? "none"))", noteSelection != "Notes/Sub")
            // on its name: the folder opens
            clickFolderRow(at: 60)
            _ = await s.wait(3) { sidebarSelection == .folder("Notes/Sub") }
            s.check("a click on a folder's name in the list opens it (\(String(describing: sidebarSelection)))", sidebarSelection == .folder("Notes/Sub"))
            s.finish()
        }
    }
}
#endif
