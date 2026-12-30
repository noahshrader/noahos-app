#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devHitTest`: says which view the window would hand a click at points in the top strip (a click cannot
    /// be sent from outside, and a header control that never receives one is invisible in a screenshot), then exits.
    func runHitTestScenario() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            guard let window = NSApp.windows.first(where: { $0.isVisible }), let frameView = window.contentView?.superview else { print("HITTEST no window"); exit(1) }
            let top = window.frame.height
            for (name, x, y) in [("sidebar toggle", 108.0, 26.0), ("list header", 80.0, 26.0), ("sidebar search icon", 150.0, 70.0), ("below the strip", 80.0, 100.0)] {
                var chain: [String] = []
                var view = frameView.hitTest(NSPoint(x: x, y: top - y))
                while let v = view, chain.count < 8 { chain.append(String(describing: type(of: v))); view = v.superview }
                print("HITTEST \(name) (\(Int(x)), \(Int(y))): \(chain.joined(separator: " < "))")
            }
            exit(0)
        }
    }
}
#endif
