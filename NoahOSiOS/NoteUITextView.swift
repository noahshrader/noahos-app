import UIKit

/// The note's text view as the formatting controls see it, and what it adds to a text view: the title above its text, the text's
/// width told to whoever fits tables to it, a bar above the keyboard, and taps that are for a checkbox or a link.
final class NoteUITextView: UITextView, EditableText, UIGestureRecognizerDelegate {
    var onColumnWidthChange: ((CGFloat) -> Void)?
    var onIndent: ((Formatting.IndentDirection) -> Void)?
    /// Backspace with the caret at the start of the text: true if it went up to the title.
    var onBackspaceAtStart: (() -> Bool)?
    /// What a tap at a point is for, if not for the caret; and the tap. (Optional, and the others lazy: `UITextView(usingTextLayoutManager:)`
    /// does not run this class's own initializers, so a property has no default value but nil, zero and false.)
    var targetAt: ((CGPoint) -> NoteTextView.Coordinator.TapTarget?)?
    var onTap: ((NoteTextView.Coordinator.TapTarget) -> Void)?
    private var columnWidth: CGFloat = 0
    /// The room above the text, once the title and its spacing are over.
    private static let textTop: CGFloat = 8
    /// The look of a large title, as the other screens have, and how far below the bar the system puts one.
    static let screenTitleFont = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .largeTitle).pointSize, weight: .bold)
    private static let screenTitleTop: CGFloat = 2
    /// Whether an edit of the formatting controls is being made, which is not the person's typing.
    private(set) var isApplying = false

    lazy var formatBar = FormatBar()
    /// Whether the bar is over the keyboard: not for the Scratchpad, which keeps the Markdown but has no controls.
    var showsFormatBar = true
    /// What goes with the keyboard: the bar, or nothing.
    var keyboardBar: FormatBar? { showsFormatBar ? formatBar : nil }
    /// The menu of a picture, brought up by a touch and hold on it.
    lazy var pictureMenu = PictureMenu(in: self)
    /// The editing of a table's cells, in a text view over the cell being edited.
    lazy var cells = PhoneTableCellEditing()

    /// The note's title, which is its file's name: edited here, and the note renamed when it is left.
    /// Lazy, because `UITextView(usingTextLayoutManager:)` does not run this class's own initializers.
    lazy var noteTitleView: UITextView = {
        let field = NoteTitleTextView()
        field.isScrollEnabled = false
        field.backgroundColor = .clear
        field.textColor = Palette.label
        field.textContainerInset = .zero
        field.textContainer.lineFragmentPadding = 0
        field.autocapitalizationType = .sentences
        field.returnKeyType = .next
        field.accessibilityTraits = .header
        addSubview(field)
        return field
    }()
    /// The title as the note has it, while it is being edited.
    var titleBeforeEditing: String?
    /// Whether the title view holds the screen's own title (`NoteTextView.Title.screen`), not the note's name.
    var titleIsScreenTitle = false

    private lazy var tap: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        recognizer.delegate = self
        addGestureRecognizer(recognizer)
        return recognizer
    }()

    /// Plain text with Markdown in it: nothing is rewritten as it is typed (quotes, dashes), and the bar, where it has one, is above the keyboard.
    func configureForMarkdown() {
        configureMarkdownTyping()
        inputAccessoryView = keyboardBar
        _ = tap
        _ = pictureMenu
    }

    // MARK: Under the keyboard

    /// The note is as tall as the screen and the keyboard and its bar are in front of it, as in Apple Notes: the text rolls behind them (the
    /// bar is glass, and shows it), and the room the keyboard takes is a bottom inset, so that the end of the note and the caret can still be
    /// brought above it.
    /// While the text is in a window: the keyboard's and the app's coming and going. Lazy, like the rest here: the view is made by UIKit's own initializer, which does not run Swift's
    /// property defaults, and `didMoveToWindow` is its first call.
    private lazy var observers: [NSObjectProtocol] = []
    /// What had the keyboard when the app went to the background (the text, the title, a table's cell). It lets go of it there and takes it again when the app is
    /// back: left to the system, the keyboard comes back sliding up under its bar, which is already in place and hangs there until the keyboard reaches it; taken
    /// again, the keyboard comes up with its bar, as it always does. Nothing is kept for a keyboard that was put away.
    private weak var editingInBackground: UIView?

    /// Shake and three-finger undo go to the first responder, whose undo manager they use: with the keyboard down the text is not it, so the stand-in is, for the
    /// same undo manager. It takes over when the text lets go of being the first responder and nothing else has it (not another field, not a table's cell), and
    /// when the keyboard is down, not while it is going down: taking the focus then stops it going, and leaves the bar above it where it was.
    /// It is in the window, not in the text: the bar above the keyboard is the first responder's, or that of a responder after it in the chain, so in the text it
    /// would have the text's bar, which would stay up with no keyboard under it.
    private lazy var undoStandIn: UndoStandIn = {
        let standIn = UndoStandIn()
        standIn.text = self
        return standIn
    }()
    private var isKeyboardUp = false
    private var standsInWhenKeyboardIsDown = false

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            if isKeyboardUp { standsInWhenKeyboardIsDown = true }
            else { DispatchQueue.main.async { [weak self] in self?.standInForUndo() } }
        }
        return resigned
    }

    private func keyboardDidHide() {
        guard standsInWhenKeyboardIsDown else { return }
        standsInWhenKeyboardIsDown = false
        standInForUndo()
    }

    private func standInForUndo() {
        guard let window, UIResponder.current == nil else { return }
        if undoStandIn.superview !== window { window.addSubview(undoStandIn) }
        _ = undoStandIn.becomeFirstResponder()
    }

    /// What is to take the keyboard once the note's screen has come in (the text, or the title of a new note).
    private weak var focusWhenShown: UIView?

    /// `target` takes the keyboard once the note's screen has finished coming in: the screen slides in, and then the keyboard comes up with its bar. Taken before or
    /// during the slide, the keyboard came in from the side with the screen, its glass bar dark until the slide ended.
    func focusOnceShown(_ target: UIView) {
        focusWhenShown = target
        focusIfShown()      // else when the screen is put in the window (`didMoveToWindow`), which is when its slide starts
    }

    /// Once the slide has begun (a turn of the run loop after the screen is in the window), if the text is in a window and is waiting to focus.
    private func focusIfShown() {
        guard window != nil, focusWhenShown != nil else { return }
        DispatchQueue.main.async { self.focusAfterTransition() }
    }

    private func focusAfterTransition() {
        guard let target = focusWhenShown, window != nil else { return }
        var responder: UIResponder? = self
        while let next = responder, !(next is UIViewController) { responder = next.next }
        guard let coordinator = (responder as? UIViewController)?.transitionCoordinator else {      // none: the screen is not coming in
            focusWhenShown = nil
            target.becomeFirstResponder()
            return
        }
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self, self.focusWhenShown === target else { return }
            self.focusWhenShown = nil
            if !context.isCancelled { target.becomeFirstResponder() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        focusIfShown()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard window != nil else { undoStandIn.removeFromSuperview(); return }      // the note is left: so is its stand-in
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.putEditingAway() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resumeEditing() }
            },
            center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated { self?.keyboardWillChange(note) }
            },
            center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardDidHide() }
            },
        ]
    }

    /// The app has gone to the background.
    private func putEditingAway() {
        guard let editing = [self, noteTitleView, cells.editingView].lazy.compactMap({ $0 }).first(where: { $0.isFirstResponder }) else { return }
        editingInBackground = editing
        UIView.performWithoutAnimation { _ = editing.resignFirstResponder() }
    }

    /// The app is active again.
    private func resumeEditing() {
        guard let editing = editingInBackground else { return }
        editingInBackground = nil
        if editing.window != nil { editing.becomeFirstResponder() }
    }

    private func keyboardWillChange(_ note: Notification) {
        guard let window, let info = note.userInfo, let screenFrame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        isKeyboardUp = screenFrame.minY < window.screen.bounds.maxY
        let keyboard = window.screen.coordinateSpace.convert(screenFrame, to: self)
        // What the keyboard covers of the view; the safe area at the bottom is already in the adjusted inset.
        let inset = max(0, bounds.maxY - keyboard.minY - safeAreaInsets.bottom)
        guard contentInset.bottom != inset else { return }
        let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0.25
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int).map { UIView.AnimationOptions(rawValue: UInt($0) << 16) } ?? .curveEaseInOut
        UIView.animate(withDuration: duration, delay: 0, options: [curve, .beginFromCurrentState]) {   // with the keyboard, not after it
            self.contentInset.bottom = inset
            self.verticalScrollIndicatorInsets.bottom = inset
            if let cell = self.cells.editingView { self.scrollRectToVisible(cell.frame.insetBy(dx: 0, dy: -8), animated: false) }
            else if self.isFirstResponder, let caret = self.selectedTextRange?.end { self.scrollRectToVisible(self.caretRect(for: caret).insetBy(dx: 0, dy: -8), animated: false) }
        }
    }

    var isComposing: Bool { markedTextRange != nil }
    var content: String { text }
    var selection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }

    /// Replaces the characters of the edit as one undoable change (through the text input, which the system's undo watches).
    func apply(_ edit: TextEdit, selection: NSRange?) {
        isApplying = true
        applyEdit(edit, selection: selection)
        isApplying = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let left = textContainerInset.left + textContainer.lineFragmentPadding
        let width = (bounds.width - textContainerInset.left - textContainerInset.right - 2 * textContainer.lineFragmentPadding).rounded(.down)
        if width > 0 {
            let height = noteTitleView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
            let y = titleIsScreenTitle ? Self.screenTitleTop : NoteTitleSpacing.top
            noteTitleView.frame = CGRect(x: left, y: y, width: width, height: height)
            let top = y + height + NoteTitleSpacing.bottom + Self.textTop
            if textContainerInset.top != top { textContainerInset.top = top }
        }
        if width > 0, width != columnWidth { columnWidth = width; onColumnWidthChange?(width) }
        cells.reposition()
    }

    // MARK: Keys

    override var keyCommands: [UIKeyCommand]? {
        let deeper = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(indentDeeper))
        let shallower = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(indentShallower))
        for command in [deeper, shallower] { command.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + [deeper, shallower]
    }

    /// The system gives the delegate nothing to decide when there is nothing before the caret to delete, so Backspace at the start of the
    /// text is caught here.
    override func deleteBackward() {
        if onBackspaceAtStart?() == true { return }
        super.deleteBackward()
    }

    @objc private func indentDeeper() { onIndent?(.deeper) }
    @objc private func indentShallower() { onIndent?(.shallower) }

    // MARK: Taps

    /// The text's own single tap would put the caret under a checkbox or a link: where the tap is for one of them, it is not begun.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        let isTarget = targetAt?(recognizer.location(in: self)) != nil
        if recognizer === tap { return isTarget }
        if let other = recognizer as? UITapGestureRecognizer, other.numberOfTapsRequired == 1, isTarget { return false }
        return super.gestureRecognizerShouldBegin(recognizer)
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        if let target = targetAt?(recognizer.location(in: self)) { onTap?(target) }
    }

    /// The point in the text container's own coordinates, which the text layout's are in.
    func textContainerPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
    }

    func previewFragment(at point: CGPoint) -> PreviewFragment? {
        textLayoutManager?.textLayoutFragment(for: textContainerPoint(point)) as? PreviewFragment
    }
}

extension NoteUITextView: StyledTextView {
    var styledStorage: NSTextStorage? { textStorage }
    func replaceAllText(with text: String) { textStorage.replaceCharacters(in: NSRange(location: 0, length: textStorage.length), with: text) }
    func useTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }
    var linkAppearance: [NSAttributedString.Key: Any] { get { linkTextAttributes ?? [:] } set { linkTextAttributes = newValue } }
    /// Draws the fragment again: TextKit 2 draws each in a view of its own under the text view, which the fragment's frame is in.
    func redraw(_ fragment: NSTextLayoutFragment) {
        let frame = fragment.layoutFragmentFrame.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
        func mark(_ view: UIView) {
            for sub in view.subviews where sub.convert(sub.bounds, to: self).intersects(frame) { sub.setNeedsDisplay(); mark(sub) }
        }
        mark(self)
    }
}

extension UITextView {
    /// Plain text with Markdown in it: nothing is rewritten as it is typed (quotes, dashes).
    func configureMarkdownTyping() {
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        autocapitalizationType = .sentences
    }

    /// Replaces the characters of the edit as one undoable change (through the text input, which the system's undo watches). The selection
    /// afterwards is the edit's, unless `selection` says otherwise.
    func applyEdit(_ edit: TextEdit, selection: NSRange?) {
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length), let range = textRange(from: start, to: end) else { return }
        replace(range, withText: edit.replacement)
        selectedRange = selection ?? edit.selection
    }
}

/// A view that is nothing to see or touch and can be the first responder, with the text's undo manager (`NoteUITextView.undoStandIn`).
private final class UndoStandIn: UIView {
    weak var text: UITextView?

    override var canBecomeFirstResponder: Bool { true }
    override var undoManager: UndoManager? { text?.undoManager }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

private extension UIResponder {
    private static weak var found: UIResponder?
    @objc private func foundAsFirstResponder() { Self.found = self }

    /// The first responder, or nil when there is none: an action with no target goes to the first responder, and up the chain from it.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(foundAsFirstResponder), to: nil, from: nil, for: nil)
        return found
    }
}
