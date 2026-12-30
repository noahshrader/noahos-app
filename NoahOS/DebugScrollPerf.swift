#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devScrollPerf Planner/2026,Areas/Meetings` (with `-devWorkspace` on a disposable workspace) scrolls each folder's note list at a steady speed, twice (the
    /// pictures cold, then kept), and prints how long the main thread took between frames: the mean, the worst, and how many frames came late, and where the frames over 30 ms
    /// were (`-start <points>` begins the scroll that far down, `-speed <points>` is how far it goes a frame). The planner's list once had 50 ms frames as it left the days' room.
    func runScrollPerfScenario() {
        Task { @MainActor in
            let s = Scenario()
            _ = await s.wait(30) { index.notes.count >= 700 }
            let places = (LaunchArguments.value(after: "-devScrollPerf") ?? "").split(separator: ",").map(String.init)
            let speed = CGFloat(Double(LaunchArguments.value(after: "-speed") ?? "") ?? 12)      // points a frame
            let start = CGFloat(Double(LaunchArguments.value(after: "-start") ?? "") ?? 0)
            for place in places {
                sidebarSelection = .folder(place)
                try? await Task.sleep(for: .seconds(3))
                guard let window = NSApp.windows.first(where: { $0.isVisible }) else { s.check("a window", false); s.finish() }
                func lists(_ view: NSView) -> [NSScrollView] {
                    var found: [NSScrollView] = []
                    if let scroll = view as? NSScrollView, let table = scroll.documentView as? NSTableView, table.numberOfRows > 200 { found.append(scroll) }
                    return found + view.subviews.flatMap(lists)
                }
                guard let scroll = window.contentView.flatMap(lists)?.first else { FileHandle.standardError.write(Data("\(place): no list of 200 rows or more\n".utf8)); continue }
                for pass in ["cold", "kept"] {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top)); scroll.reflectScrolledClipView(scroll.contentView)
                    try? await Task.sleep(for: .seconds(1))
                    let times = await scrolling(scroll, from: start, by: speed, for: 4)
                    report("\(place) \(pass)", times, speed: speed)
                }
            }
            s.finish()
        }
    }

    /// Scrolls `scroll` `points` down from `start` below its top at every frame for `seconds`, and returns what each frame took, the time it was late included.
    private func scrolling(_ scroll: NSScrollView, from start: CGFloat, by points: CGFloat, for seconds: Double) async -> [Double] {
        var times: [Double] = []
        var last = CACurrentMediaTime(), y = -scroll.contentInsets.top + start
        let end = last + seconds
        while CACurrentMediaTime() < end {
            try? await Task.sleep(for: .milliseconds(1))      // yields: a frame's work is whatever runs before this comes back
            let now = CACurrentMediaTime()
            guard now - last >= 1.0 / 60 else { continue }
            y += points
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            CATransaction.flush()
            times.append(CACurrentMediaTime() - now + (now - last - 1.0 / 60))
            last = CACurrentMediaTime()
            await Task.yield()
        }
        return times
    }

    private func report(_ name: String, _ times: [Double], speed: CGFloat) {
        let sorted = times.sorted(), count = max(times.count, 1)
        let mean = times.reduce(0, +) / Double(count), p95 = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count) * 0.95)], worst = sorted.last ?? 0
        let late = times.filter { $0 > 0.012 }.count
        let spikes = times.enumerated().filter { $0.element > 0.03 }.map { "#\($0.offset)@\(Int(Double($0.offset) * Double(speed)))pt \(Int($0.element * 1000))ms" }.joined(separator: ", ")
        let line = String(format: "%@: %d frames, mean %.1f ms, p95 %.1f ms, worst %.1f ms, %d over 12 ms", name, times.count, mean * 1000, p95 * 1000, worst * 1000, late)
        FileHandle.standardError.write(Data((line + (spikes.isEmpty ? "" : "; over 30 ms: " + spikes) + "\n").utf8))
    }
}
#endif
