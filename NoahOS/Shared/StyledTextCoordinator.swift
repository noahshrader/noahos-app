#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// What `StyledTextCoordinator` needs of a note's text view on either platform: the text to style and how to put text, typing
/// attributes and the caret in it. The two platforms spell these differently (an `NSTextView` has an optional storage and a
/// `string`, a `UITextView` a storage that is always there and a `text`), so each view says it once, here, and the coordinator
/// is written once.
@MainActor protocol StyledTextView: EditableText {
    var textLayoutManager: NSTextLayoutManager? { get }
    var styledStorage: NSTextStorage? { get }
    var undoManager: UndoManager? { get }
    /// Replaces all of the text, as a load does.
    func replaceAllText(with text: String)
    /// What typed text looks like at the caret.
    func useTypingAttributes(_ attributes: [NSAttributedString.Key: Any])
    /// Draws the fragment again, as it is laid out.
    func redraw(_ fragment: NSTextLayoutFragment)
    /// How text with a link in it is drawn (the view's `linkTextAttributes`).
    var linkAppearance: [NSAttributedString.Key: Any] { get set }
}

/// What the Mac's and the phone's text-view coordinators do the same way: they own the `LivePreviewStyler` and keep it in step with
/// the text. They are the delegate of the text layout (which draws a line as `PreviewFragment` and lays it out as the styler says),
/// they follow every change to the characters (also the ones that undo and redo make, which no delegate is told of), style what
/// changed, load a note's text, fold headings, and make the note's objects again when the text's width changes. A platform's
/// coordinator, a subclass, keeps what is the platform's: its text view's delegate, the caret, keys, gestures and what a change
/// tells the rest of the app.
@MainActor class StyledTextCoordinator<View: StyledTextView>: NSObject, NSTextLayoutManagerDelegate, NSTextContentStorageDelegate {
    let styler: LivePreviewStyler
    private(set) weak var view: View?
    /// The heading the pointer is over, which its fragment draws a chevron for (the Mac).
    var foldHover: FoldHover?
    /// Where the folds the person makes are told, once they are in the text: they are saved with the note.
    var reportFolds: (Set<String>) -> Void = { _ in }
    /// The text is being replaced by a load, which is not an edit.
    private(set) var isLoading = false
    /// Where the text changed since it was last styled.
    private var pending = PendingEdit.none
    /// The styler's model does not describe the text yet: it was edited and not styled again.
    var modelIsStale: Bool { pending != .none }
    private var changeVersion = 0, handledVersion = 0
    private var editObserver: NSObjectProtocol?
    private var iconObserver: NSObjectProtocol?
    /// How the view drew links before they were chips, kept to give back.
    private var systemLinkAppearance: [NSAttributedString.Key: Any]?
    private var appliedLinkLook: (chips: Bool, accent: AccentChoice?)?
    private var restylesObjects = false
    /// The button that says the code was copied goes back to the copy symbol after `copiedDuration`.
    private var copiedReset: Task<Void, Never>?
    private static var copiedDuration: Duration { .seconds(1.5) }
    /// When the objects were last made again, and what it took: the next time waits for a multiple of that (`restyleObjectsSoon`).
    private var lastObjectsRestyle: (end: ContinuousClock.Instant, cost: Duration)?
    /// How many times what making the objects took goes by before they are made again, so that however many there are they take at most a fifth of the main thread while the width
    /// changes all the time.
    private let objectsRestyleSpacing = 4

    init(typography: Typography = Typography()) {
        styler = LivePreviewStyler(typography: typography)
        super.init()
    }
    deinit {
        if let editObserver { NotificationCenter.default.removeObserver(editObserver) }
        if let iconObserver { NotificationCenter.default.removeObserver(iconObserver) }
    }

    /// Makes this the delegate of the view's text layout and follows every change to its characters. AppKit and UIKit send no "text
    /// changed" to the text view's delegate when the undo manager undoes or redoes an edit, but every change to the characters passes
    /// through the text storage, which announces it: a change that the delegate has not already handled is handled right after.
    func attach(to view: View) {
        self.view = view
        view.textLayoutManager?.delegate = self
        (view.textLayoutManager?.textContentManager as? NSTextContentStorage)?.delegate = self
        iconObserver.map(NotificationCenter.default.removeObserver)
        iconObserver = NotificationCenter.default.addObserver(forName: LinkIconStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.redrawLinkChips() }
        }
        guard let storage = view.styledStorage else { return }
        editObserver.map(NotificationCenter.default.removeObserver)
        editObserver = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main) { [weak self, weak storage] _ in
            MainActor.assumeIsolated {
                guard let self, let storage, !self.isLoading, storage.editedMask.contains(.editedCharacters) else { return }
                self.pending.record(storage.editedRange)
                self.changeVersion += 1
                let version = self.changeVersion
                DispatchQueue.main.async { if self.handledVersion < version { self.textChanged() } }
            }
        }
    }

    // MARK: The text layout

    func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let text = storage.textStorage, let paragraph = styler.paragraphForLayout(range, of: text) else { return nil }
        return NSTextParagraph(attributedString: paragraph)
    }

    func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        let fragment = PreviewFragment(textElement: textElement, range: textElement.elementRange)
        fragment.hover = foldHover
        fragment.copyButton = styler.codeCopyButton
        return fragment
    }

    // MARK: Changes to the text

    /// The text changed, by typing or by undo: it is styled, and then the platform tells the rest of the app.
    final func textChanged() {
        guard let view else { return }
        handledVersion = changeVersion
        restyle(view)
        textWasChanged(in: view)
    }

    /// Called once what changed has been styled: the platform's part of a change to the text (the note is unsaved, the formatting
    /// controls and the cells are told).
    func textWasChanged(in view: View) {}

    /// Styles what changed. Never mid-composition: the marked text must stay as the input method has it.
    private func restyle(_ view: View) {
        guard !view.isComposing, let storage = view.styledStorage else { return }
        styler.textChanged(storage, selection: view.selection, edited: pending.range)
        pending = .none
        noteWasStyled()
    }

    /// The text view gained or lost the focus (the first responder on the Mac, the editing on the phone).
    final func focusChanged(to focused: Bool) {
        guard let storage = view?.styledStorage else { return }
        styler.focusChanged(to: focused, restyling: modelIsStale ? nil : storage)
    }

    // MARK: Code blocks

    /// The copy button of the code block that has `offset` in it shows (the pointer is over the block, or the caret is in it), or, with nil, none does.
    final func showCodeCopy(at offset: Int?) {
        guard !modelIsStale, let view, !view.isComposing else { return }
        redrawLines(startingAt: styler.showCodeCopy(at: offset))
    }

    /// Copies the code of the block that has `offset` in it, which its button says for a moment.
    final func copyCode(at offset: Int) {
        guard !modelIsStale, let view, let range = styler.codeRange(containing: offset) else { return }
        Pasteboard.copy((view.content as NSString).substring(with: range))
        redrawLines(startingAt: styler.setCodeCopied(true))
        copiedReset?.cancel()
        copiedReset = Task { [weak self] in
            try? await Task.sleep(for: Self.copiedDuration)
            guard !Task.isCancelled, let self, !self.modelIsStale else { return }
            self.redrawLines(startingAt: self.styler.setCodeCopied(false))
        }
    }

    /// Draws the lines that start at `starts` again, as they are laid out: not styled again, which would have TextKit measure them again.
    private func redrawLines(startingAt starts: [Int]) {
        guard let manager = view?.textLayoutManager, let content = manager.textContentManager else { return }
        for start in starts {
            guard let location = content.location(content.documentRange.location, offsetBy: start),
                  let fragment = manager.textLayoutFragment(for: location) else { continue }
            view?.redraw(fragment)
        }
    }

    /// The note was styled: what the styler now knows of it that the text view needs. Typed text looks as the text at the caret does;
    /// a platform adds what else depends on the note's structure.
    func noteWasStyled() {
        refreshTypingAttributes()
    }

    /// What typed text looks like at the caret: the surrounding text's style, never a hidden marker's. On the empty line that ends a note,
    /// which TextKit lays out from the typing attributes while the caret is on it, the line is laid out again from these: the text view sets
    /// its own as the caret arrives (the line break's, which is the line above's paragraph: a heading's room above it), and the line laid
    /// out from them would stand, the caret below where what is typed there goes, until something is typed.
    final func refreshTypingAttributes() {
        guard let view, let storage = view.styledStorage else { return }
        let caret = view.selection.location
        view.useTypingAttributes(styler.typingAttributes(in: storage, caret: caret))
        if styler.isOnEmptyLastLine(caret, in: storage), let layout = view.textLayoutManager {
            layout.enumerateTextLayoutFragments(from: layout.documentRange.endLocation, options: [.reverse]) { fragment in
                layout.invalidateLayout(for: fragment.rangeInElement)
                return false
            }
        }
    }

    /// The selection moved: the links it touches show their markers, and typed text looks as the text at the caret does. Never
    /// mid-composition.
    final func styleSelection(_ selection: NSRange) {
        guard let view, !view.isComposing, let storage = view.styledStorage else { return }
        styler.selectionChanged(storage, to: selection)
        refreshTypingAttributes()
    }

    // MARK: Link chips

    /// Sets whether links are chips: the styler makes them, and the view draws a link's text as a chip's (in the accent colour, with no underline) or as it did, in the link colour. The note is to be styled
    /// again after a change.
    final func setLinkChips(_ on: Bool) {
        guard on != styler.showsLinkChips else { return }
        styler.showsLinkChips = on
        refreshLinkAppearance()
    }

    /// Draws a link's text in the link colour (`Palette.link`, the accent: the system's own is blue whatever the accent is), as a chip's if links are chips. Again when the accent
    /// changes, which is why the views ask whenever they take a typography.
    final func refreshLinkAppearance() {
        guard let view, appliedLinkLook?.chips != styler.showsLinkChips || appliedLinkLook?.accent != AccentTheme.choice else { return }
        appliedLinkLook = (styler.showsLinkChips, AccentTheme.choice)
        let system = systemLinkAppearance ?? view.linkAppearance
        systemLinkAppearance = system
        var look = system
        look[.foregroundColor] = Palette.link
        view.linkAppearance = styler.showsLinkChips ? LinkChipLook.linkAppearance(over: look) : look
    }

    /// A site's icon has arrived: the lines that have a chip are drawn again.
    private func redrawLinkChips() {
        guard styler.showsLinkChips, let view, let layout = view.textLayoutManager else { return }
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            guard let text = (fragment.textElement as? NSTextParagraph)?.attributedString, text.length > 0 else { return true }
            var hasChip = false
            text.enumerateAttribute(LinkChipLook.key, in: NSRange(location: 0, length: text.length)) { value, _, stop in
                if value != nil { hasChip = true; stop.pointee = true }
            }
            if hasChip { view.redraw(fragment) }
            return true
        }
    }

    // MARK: Loading

    /// Replaces the whole text with what `session` loaded (a note was opened, or loaded again after another change to its file) and
    /// styles it, with the caret where it was if the load kept the place (and moved by the merge, if it moved lines), and else at the
    /// start. `folded` is what is folded in the note, or nil to leave it as it is. Clears undo: it must not undo into another note's,
    /// or an earlier version's, text.
    final func load(from session: NoteFileSession, folded: Set<String>?) {
        guard let view, let storage = view.styledStorage else { return }
        let kept = session.keepsPositionOnLoad ? session.position(afterLoad: view.selection.location) : 0
        isLoading = true
        view.replaceAllText(with: session.text)
        view.selection = NSRange(location: min(kept, (session.text as NSString).length), length: 0)
        styler.restyleAll(storage, selection: view.selection, folded: folded)
        pending = .none; handledVersion = changeVersion
        noteWasStyled()
        view.undoManager?.removeAllActions()
        isLoading = false
    }

    /// Shows the files the note embeds, from where `embeds` says they are. `redraw` draws the text again when a picture has been
    /// decoded.
    final func showEmbeds(from embeds: EmbedSource?, displayScale: CGFloat, redraw: @escaping () -> Void) {
        styler.embeds = embeds
        styler.displayScale = displayScale
        styler.redraw = redraw
        styler.diagramsDrawn = { [weak self] in self?.restyleObjectsSoon() }
    }

    // MARK: Width and objects

    /// Tables, the properties box and the embedded files are made again for the new width, once the layout pass that found it is over.
    final func columnWidthChanged(_ width: CGFloat) {
        styler.columnWidth = width
        restyleObjectsSoon()
    }

    /// Makes the note's objects (tables, pictures, diagrams, the properties) again, once the pass that asked for it is over (the text's
    /// width changes during a layout). While the width changes all the time, as a window being resized does, it is not done more often than a fraction
    /// of the time allows: a note with a few objects is made again for every width, and one with many (about 16 ms at 55 tables) every few frames,
    /// and for the last width always.
    final func restyleObjectsSoon() {
        guard !restylesObjects else { return }
        restylesObjects = true
        let clock = ContinuousClock()
        let wait = lastObjectsRestyle.map { max(.zero, $0.end + $0.cost * objectsRestyleSpacing - clock.now) } ?? .zero
        let work = { [weak self] in
            guard let self else { return }
            restylesObjects = false
            guard let view, !modelIsStale, !view.isComposing, let storage = view.styledStorage else { return }
            let begin = clock.now
            styler.restyleObjects(in: storage)
            lastObjectsRestyle = (clock.now, clock.now - begin)
        }
        if wait == .zero { DispatchQueue.main.async(execute: work) }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + wait / .seconds(1), execute: work) }
    }

    // MARK: Folds

    /// Folds exactly these headings, and reports them.
    final func setFolds(_ folds: Set<String>) {
        guard let storage = view?.styledStorage else { return }
        reportFolds(styler.setFolds(folds, in: storage))
    }

    /// A caret that is in what is folded away (typing after a folded heading, a search hit, a jump to a heading) opens it.
    final func openFold(hidingOffset offset: Int) {
        if let fold = styler.fold(hidingOffset: offset) { setFolds(styler.folded.subtracting([fold.key])) }
    }

    /// Folds the heading, or opens it if it is folded. A caret left inside what is now folded away goes to the end of its heading.
    final func toggleFold(_ key: String) {
        guard let view, !modelIsStale else { return }
        setFolds(styler.foldsToggling(key))
        if let caret = styler.caretOutOfFold(view.selection.location) { view.selection = NSRange(location: caret, length: 0) }
    }

    // MARK: What the note's editors read of the model

    /// The note's tables, unless the model is stale.
    final var currentTables: [TableBlock]? { modelIsStale ? nil : styler.model.tables }
    /// The note's properties, unless the model is stale.
    final var currentProperties: PropertiesBlock? { modelIsStale ? nil : styler.model.properties }

    /// The edit that removes the table that starts at `start`, unless the model is stale.
    final func removal(ofTableAt start: Int) -> TextEdit? {
        modelIsStale ? nil : styler.model.removal(ofObject: styler.model.lineIndex(at: start))
    }

    /// Where the text starts (under the properties, if the note has them) when the caret is where Backspace goes on up to the title
    /// (`LivePreviewModel.isAtTextStart`), with nothing selected: not while the model is stale or the text is being composed.
    final func caretAtTextStart() -> Int? {
        guard let view, !modelIsStale, !view.isComposing else { return nil }
        let selection = view.selection
        return selection.length == 0 && styler.model.isAtTextStart(selection.location) ? styler.model.textStart : nil
    }
}
