import AppKit
import SwiftUI

/// The window's top strip, as a title bar: dragging it moves the window, and a double click does what the person chose in System Settings
/// (Desktop & Dock, "Double-click a window's title bar to"). The window has no toolbar and a hidden title bar, so the system's own title
/// bar is only the top part of the strip, and below it a click went to what is under the strip (the list, the note's text). Laid over what
/// scrolls under the strip and under the headers' controls, which keep their clicks. Like a title bar, it takes the first click of a window
/// that is not in front, and its drag is AppKit's own (`performDrag`), so snapping and tiling work.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }      // the window is moved below, so that a double click is heard too
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)       // "Maximize", "Fill", and the default
                }
            } else {
                window.performDrag(with: event)
            }
        }
    }
}

extension View {
    /// The window's top strip, over this view's top edge, as a title bar (`WindowDragArea`).
    func windowDragStrip() -> some View {
        overlay(alignment: .top) { WindowDragArea().frame(height: WindowLayout.topStripHeight) }
    }
}
