#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devTrafficLights` (with `-devWorkspace` on a folder that is empty or not there: `BenchWorkspace` makes 240 notes in it) changes the
    /// folder again and again, which changes the window's title, and checks that the window's traffic lights are where `TrafficLights` puts them in
    /// every frame that is drawn: AppKit moves them when the title bar is laid out again, and they are not to be seen there, even for a frame (they
    /// flashed up and back down). Each frame is looked at once Core Animation has committed it, and the corner of the window is rendered as it stands.
    func runTrafficLightScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(60, { index.notes.count >= 200 && !isIndexing }),
                  let window = NSApp.windows.first(where: { $0.isVisible && $0.standardWindowButton(.closeButton) != nil }),
                  let frameView = window.contentView?.superview else {
                s.check("the window and the workspace were there", false); s.finish()
            }
            _ = await s.wait(10) { NSApp.isActive && window.isKeyWindow }      // the buttons are drawn differently in a window that is not
            try? await Task.sleep(for: .seconds(1))      // the first layouts have settled
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
            let placed = buttons.map(\.frame.origin)
            s.check("the traffic lights start where they belong", placed.first?.x == TrafficLights.leftInset && placed.map(\.y).allSatisfy { $0 == placed[0].y })
            func corner() -> Int {      // what is drawn at the top left, where the buttons are
                let rect = NSRect(x: 0, y: frameView.bounds.height - 50, width: 110, height: 50)
                guard let rep = frameView.bitmapImageRepForCachingDisplay(in: rect), let pixels = rep.bitmapData else { return 0 }
                frameView.cacheDisplay(in: rect, to: rep)
                return Data(bytes: pixels, count: rep.bytesPerRow * rep.pixelsHigh).hashValue
            }
            let drawn = corner()
            var frames = 0, moved = 0, redrawn = 0
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 3_000_000) { _, _ in      // Core Animation's is at 2,000,000
                frames += 1
                if buttons.map(\.frame.origin) != placed { moved += 1 }
                if corner() != drawn { redrawn += 1 }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            let folders = ["Areas/Health", "Projects/Alpha", "Meetings", "Resources/Reading", "Archives/2024", "Areas/Work"]
            for round in 0..<18 {
                sidebarSelection = .folder(folders[round % folders.count])
                try? await Task.sleep(for: .milliseconds(200))
            }
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            FileHandle.standardError.write(Data("TRAFFIC frames drawn: \(frames), with the traffic lights off their place: \(moved), with the corner drawn differently: \(redrawn)\n".utf8))
            s.check("the window's title followed the folder", window.title == FolderPath.name(of: folders[17 % folders.count]))
            s.check("the traffic lights are in their place in every frame drawn while the folder changes", frames > 0 && moved == 0 && redrawn == 0)
            s.finish()
        }
    }
}
#endif
