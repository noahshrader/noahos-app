import SwiftUI
import UIKit

/// A note's text, styled by the same `LivePreviewStyler` and drawn by the same `PreviewFragment` as the Mac editor, in a text view that
/// edits it. The text view holds the note's exact Markdown; headings, lists, quotes and the rest are attributes on it, and the
/// Markdown shows where the caret is, as on the Mac. Tables, the properties box and embedded pictures and files are drawn in the room
/// their lines leave, and are not edited here. The note's title is above its text, as on the Mac, and scrolls with it; the Scratchpad has none, and shows its text alone.
struct NoteTextView: UIViewRepresentable {
    /// The note's name, shown above its text and edited there; nil for a note shown with its text alone (the Scratchpad).
    let title: String?
    let session: NoteFileSession
    let formatting: FormattingSession
    /// Where the note's embedded files are; without it they are shown as written.
    let embeds: EmbedSource?
    /// The caret goes in the text once it is shown (a note just made).
    let focusOnLoad: Bool
    /// The caret goes in the title, not the text.
    var focusTitleOnLoad = false
    /// The headings folded in the note, as the vault has them (they may arrive after the note is shown), and what to tell it when the
    /// person folds or opens one. A heading is folded by a tap in the room to the left of it.
    let folds: Set<String>
    let foldsChanged: (Set<String>) -> Void
    let openLink: (URL) -> Void
    /// The title was changed and left: the note is to be renamed.
    let rename: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(session: session, formatting: formatting) }

    func makeUIView(context: Context) -> UITextView {
        let view = NoteUITextView(usingTextLayoutManager: true)
        let coordinator = context.coordinator
        coordinator.attach(to: view)
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.textContainerInset = UIEdgeInsets(top: 8, left: PreviewFragment.gutter, bottom: 64, right: PreviewFragment.gutter)   // the room under the last line
        view.noteTitleView.font = coordinator.typography.platformFont(.noteTitle)
        view.noteTitleView.delegate = coordinator.titleDelegate
        view.configureForMarkdown()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard let view = view as? NoteUITextView else { return }
        let titleView = view.noteTitleView
        let hasTitle = title != nil
        titleView.isHidden = !hasTitle
        titleView.isEditable = hasTitle
        titleView.isUserInteractionEnabled = hasTitle
        titleView.font = context.coordinator.typography.platformFont(.noteTitle)
        if let title, !titleView.isFirstResponder, titleView.text != title { titleView.text = title }   // renamed elsewhere
        let coordinator = context.coordinator
        coordinator.openLink = openLink
        coordinator.rename = rename
        coordinator.focusOnLoad = focusOnLoad
        coordinator.focusTitleOnLoad = focusTitleOnLoad
        coordinator.embeds = embeds
        coordinator.foldsChanged = foldsChanged
        coordinator.vaultFolds = folds
        coordinator.showIfLoaded(in: view)
        coordinator.adoptVaultFolds(in: view)
        view.isEditable = session.status == .ready
    }

    @MainActor final class Coordinator: StyledTextCoordinator<NoteUITextView>, UITextViewDelegate {
        var openLink: (URL) -> Void = { _ in }
        var rename: (String) -> Void = { _ in }
        var focusOnLoad = false
        var focusTitleOnLoad = false
        var embeds: EmbedSource?
        var foldsChanged: (Set<String>) -> Void = { _ in }
        /// The folds the vault has for the note. They are shown when the note is, and again if they arrive later, until the person folds
        /// something: after that the person's choices are the ones on the screen (and are on their way to the vault).
        var vaultFolds: Set<String> = []
        private var shownVaultFolds: Set<String>?
        private var personHasFolded = false
        /// What the title field's delegate is told, which is the text view's: Return and leaving it.
        private(set) lazy var titleDelegate = TitleDelegate(
            commit: { [weak self] in self?.commitTitle($0) },
            returned: { [weak self] in self?.titleReturned() },
            focused: { [weak self] in self?.titleFocusChanged(to: $0) })
        private let session: NoteFileSession
        private let formatting: FormattingSession
        /// The size of the text follows the reader's chosen text size (as at the time the note is shown).
        var typography: Typography { styler.typography }
        private var appliedLoad = 0
        private var lastCaret = 0
        private var isMovingCaret = false

        init(session: NoteFileSession, formatting: FormattingSession) {
            self.session = session
            self.formatting = formatting
            super.init(typography: .phone)
            reportFolds = { [weak self] folds in
                self?.personHasFolded = true
                self?.foldsChanged(folds)
            }
        }

        /// Connects the text view to the note's sessions: what they ask of the text, and what the text tells them.
        override func attach(to view: NoteUITextView) {
            super.attach(to: view)
            view.delegate = self
            view.onColumnWidthChange = { [weak self] width in self?.columnWidthChanged(width) }
            view.onIndent = { [weak self] direction in self?.indent(direction) }
            view.onBackspaceAtStart = { [weak self] in self?.backspaceIntoTitle() ?? false }
            view.targetAt = { [weak self] point in self?.tapTarget(at: point) }
            view.onTap = { [weak self] target in self?.tapped(target) }
            view.formatBar.perform = { [weak self] in self?.perform($0) }
            session.liveText = { [weak view] in view?.text }
            formatting.text = { [weak view] in view }
            formatting.cell = { [weak view] in view?.cells.editingView }
            attachCells(of: view)
            formatting.canEdit = { [weak self] in self?.session.status == .ready }
            formatting.pendingChanged = { [weak self] _ in self?.showFormat() }
        }

        /// What the editing of a table's cells needs of the note: its tables, a way to change its text, and the cell it is editing to be marked and to
        /// have its row and column menu in the bar above the keyboard.
        private func attachCells(of view: NoteUITextView) {
            let cells = view.cells
            cells.host = view
            cells.typography = typography
            cells.tables = { [weak self] in self?.currentTables }
            cells.apply = { [weak self, weak view] edit in
                guard let self, let view else { return }
                view.apply(edit, selection: nil)
                if modelIsStale { textChanged() }      // the text view did not say it changed (it is not the one being typed in)
            }
            cells.removeTable = { [weak self, weak view] start in
                guard let self, let view, let edit = removal(ofTableAt: start) else { return }
                view.apply(edit, selection: nil)
                if modelIsStale { textChanged() }
            }
            cells.activeCellChanged = { [weak self, weak view] active in
                guard let self, let view else { return }
                styler.setActiveCell(active, in: view.textStorage)
                view.formatBar.tableMenu = active == nil ? nil : { [weak view] in view?.cells.menuElements() ?? [] }
            }
        }

        // MARK: Showing the note

        /// Puts the note's text in the view, when it has been loaded and the view does not have that load yet. Clears undo: it must not
        /// undo into another note's, or an earlier version's, text.
        func showIfLoaded(in view: NoteUITextView) {
            guard session.status != .loading, appliedLoad != session.loadCount else { return }
            appliedLoad = session.loadCount
            showEmbeds(from: embeds, displayScale: view.traitCollection.displayScale) { [weak self, weak view] in
                if let view { self?.drawPicturesAgain(in: view) }
            }
            view.cells.close(undoable: false)      // the text is not the one it was in
            load(from: session, folded: personHasFolded ? nil : vaultFolds)   // nil: as they are
            if !personHasFolded { shownVaultFolds = vaultFolds }
            lastCaret = view.selectedRange.location
            formatting.textChanged(to: session.text)
            showFormat()
            if focusOnLoad {
                focusOnLoad = false
                let target: UIView = focusTitleOnLoad ? view.noteTitleView : view
                view.focusOnceShown(target)
            }
        }

        private var isDrawingPicturesAgain = false

        /// A picture has been decoded: the note is laid out again to show it. The document is laid out whole for that, so the pictures that
        /// arrive together (a note with many, opened) are shown by one pass and not one each.
        private func drawPicturesAgain(in view: NoteUITextView) {
            guard !isDrawingPicturesAgain else { return }
            isDrawingPicturesAgain = true
            Task { [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(50))
                self?.isDrawingPicturesAgain = false
                guard let manager = view?.textLayoutManager else { return }
                manager.invalidateLayout(for: manager.documentRange)
            }
        }

        // MARK: Folds

        /// The vault's folds for the note arrived after the note was shown (the vault's settings are read with its scan): they are shown now.
        func adoptVaultFolds(in view: NoteUITextView) {
            guard appliedLoad != 0, !personHasFolded, vaultFolds != shownVaultFolds, !modelIsStale else { return }
            shownVaultFolds = vaultFolds
            styler.setFolds(vaultFolds, in: view.textStorage)
        }

        // MARK: The title

        /// The title was left: if it was changed, and is a name, the note is renamed; otherwise the name it has comes back.
        private func commitTitle(_ edited: String) {
            let title = edited.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            if !title.isEmpty, title != view?.titleBeforeEditing {
                view?.noteTitleView.text = title      // until the note has its new name
                rename(title)
            } else {
                view?.noteTitleView.text = view?.titleBeforeEditing
            }
        }

        /// Backspace at the very start of the text (under the properties, if the note has them): an empty first line is removed, then the
        /// caret is in the title, at its end, as on the Mac. False if the caret is not there, which is an ordinary Backspace.
        private func backspaceIntoTitle() -> Bool {
            guard let view, view.noteTitleView.isEditable, session.status == .ready, let start = caretAtTextStart() else { return false }
            if let edit = Formatting.removingEmptyLineBelowTitle(in: view.text, textStart: start) { view.apply(edit, selection: nil) }
            view.noteTitleView.becomeFirstResponder()
            view.noteTitleView.selectedRange = NSRange(location: (view.noteTitleView.text as NSString).length, length: 0)
            return true
        }

        /// Return in the title: a new line at the top of the text, with the caret on it.
        private func titleReturned() {
            guard let view else { return }
            view.noteTitleView.resignFirstResponder()
            if session.status == .ready, let edit = Formatting.lineBelowTitle(in: view.text) { view.apply(edit, selection: nil) }
            view.becomeFirstResponder()
        }

        // MARK: Changes to the text

        /// Return continues lists, Backspace removes what the person sees (a line's hidden marker, a styled span's character) and never
        /// half a marker, and what the note cannot take (an embedded file's or the properties' characters) is not typed in. Files are
        /// LF-only, so pasted CR and CRLF are converted.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            guard let tv = textView as? NoteUITextView, !tv.isApplying, !isLoading else { return true }
            if !modelIsStale, !tv.isComposing, styler.model.blocksEdit(in: range, replacement: replacement) {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                return false
            }
            if !replacement.isEmpty, formatting.intercept(typed: replacement, at: range, in: tv) { return false }
            let selection = tv.selectedRange
            if replacement == "\n", range.length == 0, !tv.isComposing {
                guard let edit = Formatting.returnKey(in: tv.text, caret: range.location, model: modelIsStale ? nil : styler.model) else { return true }
                tv.apply(edit, selection: nil)
                return false
            }
            if replacement.isEmpty, selection.length == 0, range.length > 0, !modelIsStale, !tv.isComposing {
                let edit = NSMaxRange(range) == selection.location ? styler.model.backspace(at: selection.location, in: tv.text)
                         : range.location == selection.location ? styler.model.deleteForward(at: selection.location, in: tv.text) : nil
                if let edit { tv.apply(edit, selection: nil); return false }
            }
            guard replacement.contains("\r") else { return true }
            let normalized = replacement.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            tv.apply(TextEdit(range: range, replacement: normalized, selection: NSRange(location: range.location + (normalized as NSString).length, length: 0)), selection: nil)
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isLoading else { return }
            textChanged()
        }

        override func textWasChanged(in tv: NoteUITextView) {
            session.textDidChange()
            formatting.textChanged(to: tv.text, propertiesShown: modelIsStale ? nil : styler.model.properties != nil)
            selectionDidChange(tv)
            tv.cells.tablesDidChange()
        }

        // MARK: Caret

        func textViewDidBeginEditing(_ textView: UITextView) { focusChanged(to: true) }
        func textViewDidEndEditing(_ textView: UITextView) { focusChanged(to: false) }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isLoading, !isMovingCaret, let tv = textView as? NoteUITextView else { return }
            selectionDidChange(tv)
        }

        /// A caret never rests inside a marker that is not shown, nor in the properties; and the formatting controls are told where it is.
        private func selectionDidChange(_ tv: NoteUITextView) {
            let selection = tv.selectedRange
            guard !modelIsStale else { return }
            openFold(hidingOffset: selection.location)   // a caret that ends up in what is folded away opens it
            if selection.length == 0 {
                var caret = styler.model.restingCaret(selection.location, from: lastCaret)
                if styler.model.isInProperties(caret) { caret = styler.model.restingCaret(caret, from: caret) }
                lastCaret = caret
                if caret != selection.location {
                    isMovingCaret = true; defer { isMovingCaret = false }
                    tv.selectedRange = NSRange(location: caret, length: 0)
                    selectionDidChange(tv)
                    return
                }
            }
            styleSelection(selection)
            formatting.selectionMoved(to: selection)
            formatting.setFormat(styler.model.format(at: selection))
            showFormat()
            capitalizeAfterMarker(tv)
        }

        /// Each sentence starts with a capital, as the keyboard does it, and so does the first word of a list item, a quote or a heading,
        /// which the keyboard does not know starts one (the marker before it is text to it). There the keyboard is asked for the first
        /// letter of a word, which is the one to come, and the sentences' rule is back as soon as the caret has moved on.
        private func capitalizeAfterMarker(_ tv: NoteUITextView) {
            guard !tv.isComposing else { return }
            let atStart = tv.selectedRange.length == 0 && !formatting.format.codeBlock && Formatting.isAfterMarker(in: tv.text, caret: tv.selectedRange.location)
            let wanted: UITextAutocapitalizationType = atStart ? .words : .sentences
            guard tv.autocapitalizationType != wanted else { return }
            tv.autocapitalizationType = wanted
            tv.reloadInputViews()
        }

        /// The bar above the keyboard shows what the caret is in.
        private func showFormat() { view?.formatBar.show(formatting.format, canEdit: session.status == .ready && !formatting.inTitle) }

        /// The caret is in the title or has left it: the bar is off while it is there.
        private func titleFocusChanged(to focused: Bool) {
            formatting.inTitle = focused
            showFormat()
        }

        // MARK: What the bar and the keys do

        private func perform(_ action: FormatBar.Action) {
            switch action {
            case .format(let action): action.perform(in: formatting)
            case .heading(let level): formatting.toggle(level.map { .heading($0) } ?? .body)
            case .indent(let direction): indent(direction)
            case .link: insertLink()
            case .table: insertTable()
            }
            showFormat()
        }

        /// A table of two rows and two columns after the caret's line, as the Mac's Table button makes it.
        private func insertTable() {
            guard let view, session.status == .ready, !modelIsStale, !view.isComposing else { return }
            view.apply(Formatting.insertingTable(rows: 2, columns: 2, in: view.text, at: view.selectedRange.location), selection: nil)
        }

        private func indent(_ direction: Formatting.IndentDirection) {
            guard let view, view.cells.active == nil, session.status == .ready, !modelIsStale, let edit = Formatting.indent(direction, in: view.text, selection: view.selectedRange) else { return }
            view.apply(edit, selection: nil)
        }

        /// Asks for a link's text and address, and puts the link where the selection was (or the caret is). A selected web address is
        /// offered as the address.
        private func insertLink() {
            guard let view, session.status == .ready, let presenter = view.window?.rootViewController?.topPresented else { return }
            let target: any UITextView & EditableText = view.cells.editingView ?? view      // in a table's cell, the link goes in the cell
            let range = target.selectedRange
            let selected = (target.text as NSString).substring(with: range)
            let fields = Formatting.linkFields(forSelection: selected)
            let alert = UIAlertController(title: "Insert Link", message: nil, preferredStyle: .alert)
            alert.addTextField { $0.placeholder = "Text"; $0.text = fields.text; $0.autocapitalizationType = .none }
            alert.addTextField { $0.placeholder = "Address"; $0.text = fields.address; $0.keyboardType = .URL; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Insert", style: .default) { [weak target] _ in
                guard let target, NSMaxRange(range) <= (target.text as NSString).length,
                      let address = Formatting.linkAddress(alert.textFields?[1].text ?? "") else { return }
                target.apply(Formatting.link(text: alert.textFields?[0].text ?? "", address: address, replacing: range), selection: nil)
            })
            presenter.present(alert, animated: true)
        }

        // MARK: Taps

        /// What a tap on the text is for, instead of placing the caret: a task's checkbox, a link, the room beside a heading, which folds it, or
        /// a table's cell, which is edited.
        enum TapTarget { case checkbox(lineStart: Int), link(URL), fold(key: String), tableCell(table: Int, cell: TableLook.Cell, point: CGPoint) }

        private func tapTarget(at point: CGPoint) -> TapTarget? {
            guard let view, !modelIsStale else { return nil }
            if let hit = tableCell(at: point, in: view) { return .tableCell(table: hit.table, cell: hit.cell, point: point) }
            if let lineStart = checkboxLineStart(at: point, in: view) { return .checkbox(lineStart: lineStart) }
            if let key = foldKey(at: point, in: view) { return .fold(key: key) }
            return linkURL(at: point, in: view).map { .link($0) }
        }

        private func tapped(_ target: TapTarget) {
            switch target {
            case .checkbox(let lineStart): formatting.toggleChecked(atLineStart: lineStart)
            case .fold(let key): if view?.isComposing == false { toggleFold(key) }
            case .tableCell(let table, let cell, let point): view?.cells.edit(cell, ofTableAt: table, caret: .point(point))
            case .link(let url):
                if url.scheme == "noahos-link" { openLink(url) } else { UIApplication.shared.open(url) }
            }
        }

        /// The cell of a table under the point, and the offset of its table's first character: not the cell that is being edited, whose text view
        /// takes its own taps, and not while the note cannot be changed.
        private func tableCell(at point: CGPoint, in view: NoteUITextView) -> (table: Int, cell: TableLook.Cell)? {
            guard view.isEditable, view.cells.editingView?.frame.contains(point) != true,
                  let content = view.textLayoutManager?.textContentManager as? NSTextContentStorage,
                  let fragment = view.previewFragment(at: point), let look = fragment.tableLook, let box = fragment.tableRect else { return nil }
            let frame = fragment.layoutFragmentFrame, p = view.textContainerPoint(point)
            guard let cell = look.cell(at: CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY)) else { return nil }
            // the fragment is the table's row that is under the point: the table begins where its first line does
            guard let start = view.cells.tableStart(containing: content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)) else { return nil }
            return (start, cell)
        }

        /// The heading that can be folded whose line is at the point, when the point is in the room to the left of its text.
        private func foldKey(at point: CGPoint, in view: NoteUITextView) -> String? {
            guard point.x < view.textContainerInset.left + view.textContainer.lineFragmentPadding else { return nil }
            return view.previewFragment(at: point)?.foldKey
        }

        /// The start of the task line whose checkbox is under the point.
        private func checkboxLineStart(at point: CGPoint, in view: NoteUITextView) -> Int? {
            guard let content = view.textLayoutManager?.textContentManager as? NSTextContentStorage,
                  let fragment = view.previewFragment(at: point), let box = fragment.checkboxRect else { return nil }
            let frame = fragment.layoutFragmentFrame, p = view.textContainerPoint(point)
            guard box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -12, dy: -12).contains(p) else { return nil }
            return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        }

        /// The link under the point: on the characters of the link itself, not in the room after the end of its line.
        private func linkURL(at point: CGPoint, in view: NoteUITextView) -> URL? {
            guard let layout = view.textLayoutManager, let content = layout.textContentManager as? NSTextContentStorage else { return nil }
            let p = view.textContainerPoint(point)
            guard let fragment = layout.textLayoutFragment(for: p) else { return nil }
            let frame = fragment.layoutFragmentFrame
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let bounds = line.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY)
                guard p.y >= bounds.minY, p.y <= bounds.maxY, p.x >= bounds.minX - 4, p.x <= bounds.maxX + 4 else { continue }
                let index = start + line.characterIndex(for: CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY))
                guard index >= 0, index < view.textStorage.length else { return nil }
                return view.textStorage.attribute(.link, at: index, effectiveRange: nil) as? URL
            }
            return nil
        }
    }
}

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
    /// The room above the text, once the title and its spacing are over (or from the top of the room under the bar, with no title).
    private static let textTop: CGFloat = 8
    /// Whether an edit of the formatting controls is being made, which is not the person's typing.
    private(set) var isApplying = false

    lazy var formatBar = FormatBar()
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

    private lazy var tap: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        recognizer.delegate = self
        addGestureRecognizer(recognizer)
        return recognizer
    }()

    /// Plain text with Markdown in it: nothing is rewritten as it is typed (quotes, dashes), and the bar is above the keyboard.
    func configureForMarkdown() {
        configureMarkdownTyping()
        inputAccessoryView = formatBar
        _ = tap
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
            var top = Self.textTop
            if !noteTitleView.isHidden {
                let height = noteTitleView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
                noteTitleView.frame = CGRect(x: left, y: NoteTitleSpacing.top, width: width, height: height)
                top += NoteTitleSpacing.top + height + NoteTitleSpacing.bottom
            }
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

private extension UIViewController {
    /// The view controller in front, which is where an alert is put.
    var topPresented: UIViewController { presentedViewController?.topPresented ?? self }
}

/// The note's title field, which shows the placeholder `VaultCore.untitled`, greyed, while it is empty: a note that has no name yet.
final class NoteTitleTextView: UITextView {
    private let placeholder = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholder.text = VaultCore.untitled
        placeholder.textColor = .placeholderText
        placeholder.isUserInteractionEnabled = false
        addSubview(placeholder)
        NotificationCenter.default.addObserver(self, selector: #selector(showPlaceholderIfEmpty), name: UITextView.textDidChangeNotification, object: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var text: String! { didSet { showPlaceholderIfEmpty() } }
    override var font: UIFont? { didSet { placeholder.font = font } }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholder.frame = CGRect(origin: CGPoint(x: textContainerInset.left + textContainer.lineFragmentPadding, y: textContainerInset.top), size: placeholder.intrinsicContentSize)
    }

    @objc private func showPlaceholderIfEmpty() { placeholder.isHidden = !(text ?? "").isEmpty }
}

/// The title field's delegate: Return goes on into the text, and leaving the field hands what is in it over.
final class TitleDelegate: NSObject, UITextViewDelegate {
    private let commit: (String) -> Void
    private let returned: () -> Void
    private let focused: (Bool) -> Void

    init(commit: @escaping (String) -> Void, returned: @escaping () -> Void, focused: @escaping (Bool) -> Void) {
        self.commit = commit
        self.returned = returned
        self.focused = focused
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        (textView.superview as? NoteUITextView)?.titleBeforeEditing = textView.text
        focused(true)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        returned()
        return false
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        focused(false)
        commit(textView.text)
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
