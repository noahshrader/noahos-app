import AppKit
import SwiftUI

extension VaultStore {
    /// Whether the keyboard is in the open note: its text, its title, or a table cell or property being written in. A caret there is the person's own, from a click.
    var noteHasKeyboard: Bool {
        guard let scroll = editor?.textView?.enclosingScrollView, let window = scroll.window, let responder = window.firstResponder as? NSView else { return false }
        let owner = (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? responder      // the title's field editor is the field's
        return owner.isDescendant(of: scroll)
    }

    /// A note or a folder was chosen in a list, by a click: it is selected, and that is all. Choosing does not put the caret in a note, so the keyboard leaves the note's text
    /// for the list that was clicked (as a click on a row that took the keyboard would have done), and the note's text is typed in only after a click into it.
    /// Where the keyboard is already elsewhere (the list, from the arrow keys) nothing changes.
    func leaveNote(forListClickedBy event: NSEvent? = NSApp.currentEvent) {
        guard noteHasKeyboard, let window = editor?.textView?.window else { return }
        var list: NSView? = event?.window === window ? window.contentView?.superview?.hitTest(event?.locationInWindow ?? .zero) : nil
        while let view = list, !(view is NSTableView) { list = view.superview }
        if let list, list.acceptsFirstResponder, window.makeFirstResponder(list) { return }
        window.makeFirstResponder(nil)
    }
}

/// Keeps `VaultStore.noteSelectionIsAccented` true to where the keyboard is and whether the window is in front, for the note list it is placed behind (`.background`):
/// it hears of every change of the window's first responder and of the window becoming or leaving the front.
struct NoteSelectionWatch: NSViewRepresentable {
    let store: VaultStore
    /// The open note changes with the list's selection, and so what the keyboard is in.
    let noteID: String?

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.store = store; view.update() }

    final class Anchor: NSView {
        weak var store: VaultStore?
        private var responderWatch: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            responderWatch = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            responderWatch = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.update() } })
            }
            update()
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        func update() {
            guard let store, let window else { return }
            let accented = window.isKeyWindow && !store.noteHasKeyboard
            if store.noteSelectionIsAccented != accented { store.noteSelectionIsAccented = accented }
        }
    }
}
