import AppKit
import SwiftUI

/// Calls `action` when a row of the list it is placed behind (`.background`) is double clicked, as the list's own outline view reports it
/// (its double action: the system's double-click interval, anywhere on the row). `action` reads the list's selection, which is then the row
/// double clicked: its first click selected it, or, where that click only brought the window to the front (the app was not), it is selected
/// here, as that click would have. A double click on no row, or on one the list does not select (a folder in the note list), is not reported.
/// A SwiftUI double-tap gesture on the rows is not used: it is tried before the click that selects them, holding that click back until it
/// knows no second one follows, and when the first click changes the selection the rows are drawn again and the gesture loses its count.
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

        /// Makes this the list's double action, again if the list was replaced or its target was changed since.
        func attach() {
            guard let found = (outline ?? coveredList?.documentView) as? NSOutlineView else { return }
            outline = found
            if found.target !== self || found.doubleAction != #selector(doubleClicked) {
                found.target = self
                found.doubleAction = #selector(doubleClicked)
            }
        }

        @objc private func doubleClicked() {
            guard let outline, outline.clickedRow >= 0 else { return }
            let row = outline.clickedRow
            if !outline.isRowSelected(row) {
                guard let item = outline.item(atRow: row), outline.delegate?.outlineView?(outline, shouldSelectItem: item) ?? true else { return }
                outline.selectRowIndexes([row], byExtendingSelection: false)
            }
            DispatchQueue.main.async { [weak self] in      // once the list has passed the selection on to what it is bound to
                guard let self, self.outline?.isRowSelected(row) == true else { return }
                self.action()
            }
        }
    }
}
