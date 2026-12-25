import UIKit

/// What a tap on the tab already shown does, on every tab: the screen shown in it goes all the way to its top, with its large title open. The system's own answer
/// to that tap is not relied on: it does nothing on some screens (Tasks, the Inbox), and on others it stops at the edge under the collapsed bar, the title shut,
/// until something pulls the list past that edge (a finger does; nothing else does).
@MainActor final class ShownTabToTop: NSObject {
    private static var running: ShownTabToTop?

    /// Scrolls the screen shown in the tab bar's tab to its top.
    static func scroll() {
        running?.stop()
        guard let list = shownScrollView() else { return }
        let run = ShownTabToTop(list: list)
        running = run
        run.start()
    }

    private weak var list: UIScrollView?
    private var frames: CADisplayLink?
    private let deadline = Date().addingTimeInterval(1.5)

    private init(list: UIScrollView) { self.list = list }

    private func start() {
        guard let list else { return }
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: true)
        frames = CADisplayLink(target: self, selector: #selector(frame))
        frames?.add(to: .main, forMode: .common)
    }

    /// Each frame until the list is at its top (for a while at most; a touch on the list ends it, the person having taken it over), then opens the title.
    @objc private func frame() {
        guard let list, Date() < deadline, !list.isTracking else { return stop() }
        guard list.contentOffset.y <= -list.adjustedContentInset.top + 0.5 else { return }
        stop()
        // A point past the edge, as a pull is, opens the large title, which makes the top further up: the list is put there.
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top - 1), animated: false)
        list.layoutIfNeeded()
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: false)
    }

    private func stop() {
        frames?.invalidate()
        frames = nil
        if Self.running === self { Self.running = nil }
    }

    /// The scroll view of the screen shown in the selected tab: the one the deepest screen on show names as its own (`contentScrollView(for:)`), or else
    /// the biggest that scrolls up and down.
    private static func shownScrollView() -> UIScrollView? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let tabs = controllers(from: window.rootViewController).first(where: { $0 is UITabBarController }) as? UITabBarController,
              let tab = tabs.selectedViewController else { return nil }
        let shown = controllers(from: tab).filter { $0.viewIfLoaded?.window != nil }
        if let named = shown.reversed().lazy.compactMap({ $0.contentScrollView(for: .top) }).first(where: { $0.window != nil }) { return named }
        return scrollViews(in: tab.view).filter { $0.window != nil && $0.contentSize.height > $0.bounds.height }.max { $0.bounds.height * $0.bounds.width < $1.bounds.height * $1.bounds.width }
    }

    /// The controller and those under it, each before its children.
    private static func controllers(from controller: UIViewController?) -> [UIViewController] {
        guard let controller else { return [] }
        return [controller] + controller.children.flatMap { controllers(from: $0) }
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        var found = view is UIScrollView ? [view as! UIScrollView] : []
        for subview in view.subviews { found += scrollViews(in: subview) }
        return found
    }
}
