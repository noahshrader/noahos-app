import AppKit
import SwiftUI

/// Calls `action` when a row of the list it is placed behind (`.background`) is double clicked, as the list's own outline view reports it
/// (its double action). A SwiftUI double-tap gesture on the rows would be tried before the click that selects them, and hold that click back
/// until it knows no second one follows. Not called for a double click on no row.
struct RowDoubleClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Anchor { Anchor() }

    func updateNSView(_ view: Anchor, context: Context) {
        view.action = action
        view.attach()
    }

    final class Anchor: NSView {
        var action: () -> Void = {}
        private weak var outline: NSOutlineView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.attach() }   // the list is a sibling, and is not there yet
        }

        func attach() {
            guard let found = coveredList?.documentView as? NSOutlineView, found !== outline else { return }
            outline = found
            found.target = self
            found.doubleAction = #selector(doubleClicked)
        }

        @objc private func doubleClicked() {
            if let outline, outline.clickedRow >= 0 { action() }
        }
    }
}
