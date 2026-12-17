import AppKit

extension NSView {
    /// For a view placed behind a SwiftUI `List` with `.background`: the list's scroll view, the one that covers the same area
    /// of the window. `nil` until the list is in the window.
    var coveredList: NSScrollView? {
        guard let root = window?.contentView else { return nil }
        let area = convert(bounds, to: nil)
        var best: (view: NSScrollView, overlap: CGFloat)?
        func visit(_ view: NSView) {
            if let scroll = view as? NSScrollView {
                let overlap = scroll.convert(scroll.bounds, to: nil).intersection(area)
                let size = overlap.isNull ? 0 : overlap.width * overlap.height
                if size > (best?.overlap ?? 0) { best = (scroll, size) }
            }
            view.subviews.forEach(visit)
        }
        visit(root)
        return best?.view
    }
}
