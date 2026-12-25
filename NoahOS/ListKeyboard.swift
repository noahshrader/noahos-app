import AppKit
import SwiftUI

extension NSView {
    /// The view that owns this one's text: a text field's field editor is the window's one text view, whose delegate is the field. Any other view is its own owner.
    var textOwner: NSView {
        (self as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? self
    }
}

extension NSWindow {
    /// Whether the keyboard is in a note's text: the text itself, or its title, or a table cell or property being written in (all of them under the note's text view).
    /// A caret there is the person's own, from a click into the note.
    var noteHasKeyboard: Bool {
        var view = (firstResponder as? NSView)?.textOwner
        while let current = view {
            if current is EditorNSTextView { return true }
            view = current.superview
        }
        return false
    }
}

/// Choosing a note or a folder in a list selects it and does no more: the caret is in a note only after a click into it.
@MainActor enum NoteKeyboard {
    /// Takes the keyboard out of the note's text for the list that the current click is on, as a click on a row that took the keyboard would have. SwiftUI's rows do not take
    /// it, so the text view would keep it and show a caret in the note that was chosen. Call it before the selection changes (the note shown is replaced by it, and the text
    /// view is not the window's until the new note's is attached). Where the keyboard is already elsewhere (in the list, from the arrow keys) nothing changes.
    static func leave() {
        guard let event = NSApp.currentEvent, let window = event.window, window.noteHasKeyboard else { return }
        var list = window.contentView?.superview?.hitTest(event.locationInWindow)
        while let view = list, !(view is NSTableView) { list = view.superview }
        if let list, list.acceptsFirstResponder, window.makeFirstResponder(list) { return }
        window.makeFirstResponder(nil)
    }
}

/// Tells `isAccented`, for the note list it is placed behind (`.background`), whether the open note's selection is shown in the accent: while the window is in front
/// and the note's text has no keyboard. It hears of every change of the window's first responder and of the window coming to the front or leaving it.
/// It also turns off the list's own drawing of its selection (the rows draw theirs, in their content, so that a swipe moves it with the row).
struct NoteSelectionWatch: NSViewRepresentable {
    @Binding var isAccented: Bool

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.isAccented = $isAccented; view.hideListSelection() }

    final class Anchor: NSView {
        var isAccented: Binding<Bool>? { didSet { update() } }
        private var responderWatch: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            responderWatch = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            responderWatch = window.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } }
            observers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            }
            update()
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func layout() { super.layout(); hideListSelection() }

        private weak var list: NSOutlineView?

        /// Stops the list this is behind from drawing its own selection. Its outline view is the one in the window that holds this view's centre (the sidebar's is elsewhere);
        /// it is looked for again only when the one found has left the window.
        func hideListSelection() {
            guard let window, let root = window.contentView else { return }
            if list?.window == nil {
                let centre = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
                func find(_ view: NSView) -> NSOutlineView? {
                    if let outline = view as? NSOutlineView, outline.convert(outline.bounds, to: nil).contains(centre) { return outline }
                    return view.subviews.lazy.compactMap(find).first
                }
                list = find(root)
            }
            if let list, list.selectionHighlightStyle != .none { list.selectionHighlightStyle = .none }
        }

        private func update() {
            guard let window, let isAccented else { return }
            let accented = window.isKeyWindow && !window.noteHasKeyboard
            if isAccented.wrappedValue != accented { isAccented.wrappedValue = accented }
        }
    }
}
