import SwiftUI
import AppKit

extension View {
    /// While `isEditing`, a click anywhere in the window outside the text being written ends the writing, as clicking away from a
    /// field does in a form. AppKit only moves the focus when the click lands on something that takes it, so a click on the
    /// sidebar's background, a heading, a button or the window's edge left a new reminder open until a click in a note.
    func endsEditingOnClickOutside(_ isEditing: Bool) -> some View {
        modifier(EndsEditingOnClickOutside(isEditing: isEditing))
    }
}

private struct EndsEditingOnClickOutside: ViewModifier {
    let isEditing: Bool
    @State private var monitor = ClickMonitor()

    func body(content: Content) -> some View {
        content
            .onChange(of: isEditing, initial: true) { _, editing in if editing { monitor.start() } else { monitor.stop() } }
            .onDisappear { monitor.stop() }
    }
}

/// Watches the window's clicks while a field is being edited, and lets each one go on to whatever it was meant for after the
/// field has let go: the click is the person's next action, and the field's text is kept (or dropped, if empty) as it is when
/// the focus moves to anything else.
private final class ClickMonitor {
    private var token: Any?

    func start() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            Self.endEditing(unlessInside: event)
            return event
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    deinit { if let token { NSEvent.removeMonitor(token) } }

    /// The text being written is the window's field editor (or a text view of its own); a click on it, or on the field that owns it,
    /// is the person placing the caret.
    @MainActor static func endEditing(unlessInside event: NSEvent) {
        guard let window = event.window, let editing = window.firstResponder as? NSView, editing is NSText,
              let hit = window.contentView?.superview?.hitTest(event.locationInWindow) else { return }
        let owner = (editing as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? editing
        guard !hit.isDescendant(of: owner) else { return }
        window.makeFirstResponder(nil)
    }
}
