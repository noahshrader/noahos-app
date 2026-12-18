import AppKit

/// How inline code that was asked for at an empty caret (`NoteEditor.pending`) is shown, and where the caret is in it. Inline code is a
/// box with room at each side of its text (`InlineCodeLook`), made by its hidden markers, so the caret, which AppKit puts beside the
/// text, has to be moved into that room to be where typing is.
final class InlineCodeCaret {
    enum State: Equatable {
        case idle
        /// Asked for at this offset, and nothing typed yet: the room of the box is drawn, and the caret is moved in, past its side.
        case waiting(at: Int)
        /// Typing goes on in it: the caret rests after the span's hidden closing marker, which is past the room at the box's end, so
        /// it is moved back before it.
        case typing
    }

    var state = State.idle { didSet { if state != oldValue { stateChanged() } } }
    /// How the box looks, which is also how wide the room at its sides is.
    var look: InlineCodeLook?
    private weak var textView: EditorNSTextView?

    /// The caret as this moved it, and by how much, so that it is not moved twice.
    private var moved: (frame: NSRect, by: CGFloat)?
    private var watch: NSKeyValueObservation?
    private weak var watched: NSTextInsertionIndicator?

    init(in textView: EditorNSTextView) { self.textView = textView }

    private var shift: CGFloat {
        guard let look else { return 0 }
        switch state {
        case .idle: return 0
        case .waiting: return look.padding
        case .typing: return -look.padding
        }
    }

    /// Keeps the caret where it belongs. AppKit sets its frame whenever it moves, so the frame is watched and moved after it.
    func follow(_ caret: NSTextInsertionIndicator?) {
        guard let caret else { return }
        if caret !== watched {
            watched = caret
            watch = caret.observe(\.frame, options: [.new]) { [weak self] caret, _ in MainActor.assumeIsolated { self?.move(caret) } }
        }
        move(caret)
    }

    private func move(_ caret: NSTextInsertionIndicator) {
        let by = shift
        guard by != 0, caret.frame != moved?.frame else { return }
        var frame = caret.frame
        frame.origin.x += by
        moved = (frame, by)   // before it is set: setting it is itself watched
        caret.frame = frame
    }

    private func stateChanged() {
        // the caret goes back where AppKit had it, unless AppKit has moved it since
        if let was = moved, shift != was.by {
            moved = nil
            if let caret = watched, caret.frame == was.frame { caret.frame = was.frame.offsetBy(dx: -was.by, dy: 0) }
        }
        textView?.needsDisplay = true
        textView?.updateInsertionPointStateAndRestartTimer(true)
    }

    /// The box that is waiting for the first thing typed: the room at each side of the caret, at the line the caret is on.
    func drawWaitingBox() {
        guard case .waiting(let offset) = state, let look, let textView, let window = textView.window else { return }
        let screen = textView.firstRect(forCharacterRange: NSRange(location: offset, length: 0), actualRange: nil)
        let caret = textView.convert(window.convertFromScreen(screen), from: nil)
        let baseline = caret.maxY + look.font.descender   // the text sits a descender above the bottom of its line
        look.fill(look.box(from: caret.minX, to: caret.minX + 2 * look.padding, baseline: baseline))
    }
}
