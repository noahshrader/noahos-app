#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devTopStrip` (with `-devWorkspace` on a workspace holding `Notes/A.md`) checks what a click in the window's top strip reaches:
    /// the drag area (`WindowDragArea`) over the sidebar, the list and the note, and still the buttons of the headers.
    func runTopStripScenario() {
        Task { @MainActor in
            let s = Scenario()
            _ = await s.wait(15) { index.notesByID["Notes/A.md"] != nil }
            noteSelection = "Notes/A.md"
            try? await Task.sleep(for: .seconds(2))
            guard let window = NSApp.windows.first(where: { $0.isVisible }), let content = window.contentView, let frame = window.contentView?.frame else { s.check("a window", false); s.finish() }
            func hit(_ x: CGFloat, _ fromTop: CGFloat) -> NSView? { content.hitTest(NSPoint(x: x, y: frame.height - fromTop)) }
            func drags(_ x: CGFloat, _ fromTop: CGFloat) -> Bool { hit(x, fromTop) is WindowDragArea.DragView }
            let stored = UserDefaults.standard.double(forKey: WindowLayout.sidebarWidth)
            let sidebar = CGFloat(stored == 0 ? 230 : stored)
            s.check("the sidebar's strip drags, high and low", drags(sidebar - 30, 10) && drags(sidebar - 30, 46))
            s.check("the list's strip drags low in the strip, beside its title", drags(sidebar + 260, 46))
            s.check("the note's strip drags low in the strip, where its text runs under it", drags(frame.width - 200, 46))
            s.check("below the strip the note's text is reached, not the drag area", !drags(frame.width - 200, 80))
            s.check("the sidebar's button is not covered", !drags(WindowLayout.trafficLightsEnd + 12, WindowLayout.topStripHeight / 2))
            s.check("the right sidebar's button is not covered", !drags(frame.width - 26, WindowLayout.topStripHeight / 2))
            // a double click on the strip is a title bar's: it zooms (or what System Settings says)
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            if action != "None", drags(frame.width - 200, 46) {
                let before = window.frame
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: frame.width - 200, y: frame.height - 46), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1) { window.sendEvent(event) }
                }
                s.check("a double click on the strip zooms the window, as a title bar's does", await s.wait(3) { window.frame != before || window.isMiniaturized })
            }
            s.finish()
        }
    }
}
#endif
