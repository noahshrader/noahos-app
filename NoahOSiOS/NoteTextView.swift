import SwiftUI
import UIKit

/// A note's text, styled by the same `LivePreviewStyler` and drawn by the same `PreviewFragment` as the Mac editor, in a text view that
/// edits it. The text view holds the note's exact Markdown; headings, lists, quotes and the rest are attributes on it, and the
/// Markdown shows where the caret is, as on the Mac. Tables, the properties box and embedded pictures and files are drawn in the room
/// their lines leave, and are not edited here. The note's title is above its text, as on the Mac, and scrolls with it; the Scratchpad has a title of the screen's own
/// there instead, as large as the other screens' titles and in line with its text.
struct NoteTextView: UIViewRepresentable {
    let title: Title
    let session: NoteFileSession
    let formatting: FormattingSession
    /// Where the note's embedded files are; without it they are shown as written.
    let embeds: EmbedSource?
    /// The caret goes in the text once it is shown (a note just made).
    let focusOnLoad: Bool
    /// The caret goes in the title, not the text.
    var focusTitleOnLoad = false
    /// The headings folded in the note, as the workspace has them (they may arrive after the note is shown), and what to tell it when the
    /// person folds or opens one. A heading is folded by a tap in the room to the left of it.
    let folds: Set<String>
    let foldsChanged: (Set<String>) -> Void
    let openLink: (URL) -> Void
    /// Delete was chosen on a picture, which is asked about first; and what the person is to be told.
    let askToDeletePicture: (PictureDeletion) -> Void, notice: (String) -> Void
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
        let side = title.textLeading - PreviewFragment.linePadding      // the text container's own padding is the rest (the screen's kind of title does not change)
        view.textContainerInset = UIEdgeInsets(top: 8, left: side, bottom: 64, right: side)   // the room under the last line
        view.noteTitleView.font = coordinator.typography.platformFont(.noteTitle)
        view.noteTitleView.delegate = coordinator.titleDelegate
        view.showsFormatBar = title.isNote      // the Scratchpad (a title of the screen's own) has none
        view.configureForMarkdown()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        guard let view = view as? NoteUITextView else { return }
        let titleView = view.noteTitleView
        view.titleIsScreenTitle = !title.isNote
        titleView.isEditable = title.isNote
        titleView.isUserInteractionEnabled = title.isNote
        let typography = context.environment.typography
        titleView.font = title.isNote ? typography.platformFont(.noteTitle) : typography.screenTitleFont
        if !titleView.isFirstResponder, titleView.text != title.text { titleView.text = title.text }   // renamed elsewhere
        let coordinator = context.coordinator
        coordinator.use(typography, linkChips: context.environment.showsLinkChips, in: view)      // before the note is shown, so that it is styled once
        coordinator.openLink = openLink
        view.pictureMenu.connect(to: coordinator, askToDelete: askToDeletePicture, notice: notice)
        coordinator.rename = rename
        coordinator.focusOnLoad = focusOnLoad
        coordinator.focusTitleOnLoad = focusTitleOnLoad
        coordinator.embeds = embeds
        coordinator.foldsChanged = foldsChanged
        coordinator.workspaceFolds = folds
        coordinator.showIfLoaded(in: view)
        coordinator.adoptWorkspaceFolds(in: view)
        view.isEditable = session.status == .ready
    }

    @MainActor final class Coordinator: StyledTextCoordinator<NoteUITextView>, UITextViewDelegate {
        var openLink: (URL) -> Void = { _ in }
        var rename: (String) -> Void = { _ in }
        var focusOnLoad = false
        var focusTitleOnLoad = false
        var embeds: EmbedSource?
        var foldsChanged: (Set<String>) -> Void = { _ in }
        /// The folds the workspace has for the note. They are shown when the note is, and again if they arrive later, until the person folds
        /// something: after that the person's choices are the ones on the screen (and are on their way to the workspace).
        var workspaceFolds: Set<String> = []
        private var shownWorkspaceFolds: Set<String>?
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
            super.init(typography: .phone())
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
            formatting.taskToggled = { [weak self] in Task { await self?.session.save() } }
            formatting.pendingChanged = { [weak self] _ in self?.showFormat() }
        }

        /// Restyles the note in another type scale, when the text size or the theme is changed, or when links become chips or stop being.
        func use(_ typography: Typography, linkChips: Bool, in view: NoteUITextView) {
            refreshLinkAppearance()
            guard styler.typography != typography || styler.showsLinkChips != linkChips else { return }
            styler.typography = typography
            setLinkChips(linkChips)
            view.cells.typography = typography
            guard let storage = view.styledStorage else { return }
            styler.restyleAll(storage, selection: view.selection, folded: nil)
            noteWasStyled()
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
            load(from: session, folded: personHasFolded ? nil : workspaceFolds)   // nil: as they are
            if !personHasFolded { shownWorkspaceFolds = workspaceFolds }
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

        /// The workspace's folds for the note arrived after the note was shown (the workspace's settings are read with its scan): they are shown now.
        func adoptWorkspaceFolds(in view: NoteUITextView) {
            guard appliedLoad != 0, !personHasFolded, workspaceFolds != shownWorkspaceFolds, !modelIsStale else { return }
            shownWorkspaceFolds = workspaceFolds
            styler.setFolds(workspaceFolds, in: view.textStorage)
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
            // what is typed (or deleted) over a selection that began in a hidden marker goes after the marker: the line stays what it is
            if !modelIsStale, !tv.isComposing {
                let visible = styler.model.visibleRange(of: range)
                if visible != range {
                    let caret = visible.location + (replacement as NSString).length
                    tv.apply(TextEdit(range: visible, replacement: replacement, selection: NSRange(location: caret, length: 0)), selection: nil)
                    return false
                }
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

        func textViewDidBeginEditing(_ textView: UITextView) { focusChanged(to: true); showCodeCopyAtCaret() }
        func textViewDidEndEditing(_ textView: UITextView) { focusChanged(to: false); showCodeCopyAtCaret() }

        /// The copy button of the code block the caret is in shows while the note is being edited: the person has clicked into the block.
        private func showCodeCopyAtCaret() {
            guard let view else { return }
            showCodeCopy(at: styler.hasFocus && view.selectedRange.length == 0 ? view.selectedRange.location : nil)
        }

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
                let caret = styler.model.restingCaret(selection.location, from: lastCaret)
                lastCaret = caret
                if caret != selection.location {
                    isMovingCaret = true; defer { isMovingCaret = false }
                    tv.selectedRange = NSRange(location: caret, length: 0)
                    selectionDidChange(tv)
                    return
                }
            }
            styleSelection(selection)
            showCodeCopyAtCaret()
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
            case .link: editLink()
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

        /// The link sheet for the selection, in the text being edited (a table's cell, or the note).
        private func linkSheet() -> (sheet: Formatting.LinkSheet, target: any UITextView & EditableText)? {
            guard let view else { return nil }
            let target: any UITextView & EditableText = view.cells.editingView ?? view      // in a table's cell, the link goes in the cell
            return (Formatting.LinkSheet(text: target.text, selection: target.selectedRange, inCell: view.cells.editingView != nil), target)
        }

        /// The link sheet (`Formatting.LinkSheet`), as an alert: Edit Link for the link the selection is in, which changes where it goes and what it is called or takes it away; else
        /// Insert Link, for a new link in place of the selection.
        private func editLink() {
            guard let view, session.status == .ready, let presenter = view.window?.rootViewController?.topPresented, let (sheet, target) = linkSheet() else { return }
            let alert = UIAlertController(title: sheet.isEditing ? "Edit Link" : "Insert Link", message: nil, preferredStyle: .alert)
            alert.addTextField { $0.placeholder = "Link To"; $0.text = sheet.address; $0.keyboardType = .URL; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
            alert.addTextField { $0.placeholder = "Name"; $0.text = sheet.name; $0.autocapitalizationType = .none }
            func apply(_ edit: TextEdit?) {
                guard let edit, NSMaxRange(edit.range) <= (target.text as NSString).length else { return }
                target.apply(edit, selection: nil)
            }
            if sheet.isEditing { alert.addAction(UIAlertAction(title: "Remove", style: .destructive) { _ in apply(sheet.removing) }) }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in apply(sheet.saving(name: alert.textFields?[1].text ?? "", typed: alert.textFields?[0].text ?? "")) })
            presenter.present(alert, animated: true)
        }

        /// The edit menu of a selection in a link has Edit Link first.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard session.status == .ready, linkSheet()?.sheet.isEditing == true else { return nil }
            let edit = UIAction(title: "Edit Link…", image: UIImage(systemName: "link")) { [weak self] _ in self?.editLink() }
            return UIMenu(children: [edit] + suggestedActions)
        }

        // MARK: Taps

        /// What a tap on the text is for, instead of placing the caret: a task's checkbox, a link, the room beside a heading, which folds it, a
        /// table's cell, which is edited, or the copy button of the code block the caret is in.
        enum TapTarget { case checkbox(lineStart: Int), link(URL), fold(key: String), tableCell(table: Int, cell: TableLook.Cell, point: CGPoint), copyCode(offset: Int) }

        private func tapTarget(at point: CGPoint) -> TapTarget? {
            guard let view, !modelIsStale else { return nil }
            if let offset = copyButtonOffset(at: point, in: view) { return .copyCode(offset: offset) }
            if let hit = tableCell(at: point, in: view) { return .tableCell(table: hit.table, cell: hit.cell, point: point) }
            if let lineStart = checkboxLineStart(at: point, in: view) { return .checkbox(lineStart: lineStart) }
            if let key = foldKey(at: point, in: view) { return .fold(key: key) }
            if let url = propertyLink(at: point, in: view) { return .link(url) }
            return linkURL(at: point, in: view).map { .link($0) }
        }

        private func tapped(_ target: TapTarget) {
            switch target {
            case .checkbox(let lineStart): formatting.toggleChecked(atLineStart: lineStart)
            case .copyCode(let offset): copyCode(at: offset)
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
                  let fragment = view.previewFragment(at: point), let look = fragment.tableLook, let box = fragment.tableRect else { return nil }
            let frame = fragment.layoutFragmentFrame, p = view.textContainerPoint(point)
            guard let cell = look.cell(at: CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY)) else { return nil }
            // the fragment is the table's row that is under the point: the table begins where its first line does
            guard let start = fragment.documentOffset.flatMap(view.cells.tableStart(containing:)) else { return nil }
            return (start, cell)
        }

        /// The web address in the properties box whose characters are under the point (the phone does not edit the box, so the room beside one is nothing).
        private func propertyLink(at point: CGPoint, in view: NoteUITextView) -> URL? {
            guard let fragment = view.previewFragment(at: point), let look = fragment.propertiesLook, let box = fragment.propertiesRect else { return nil }
            let frame = fragment.layoutFragmentFrame, p = view.textContainerPoint(point)
            return look.link(at: CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY))
        }

        /// The heading that can be folded whose line is at the point, when the point is in the room to the left of its text.
        private func foldKey(at point: CGPoint, in view: NoteUITextView) -> String? {
            guard point.x < view.textContainerInset.left + view.textContainer.lineFragmentPadding else { return nil }
            return view.previewFragment(at: point)?.foldKey
        }

        /// The offset of the line that holds the code block's copy button under the point (a button that is shown only).
        private func copyButtonOffset(at point: CGPoint, in view: NoteUITextView) -> Int? {
            guard let fragment = view.previewFragment(at: point), let box = fragment.copyRect else { return nil }
            let frame = fragment.layoutFragmentFrame
            return box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -8, dy: -8).contains(view.textContainerPoint(point)) ? fragment.documentOffset : nil
        }

        /// The start of the task line whose checkbox is under the point.
        private func checkboxLineStart(at point: CGPoint, in view: NoteUITextView) -> Int? {
            guard let fragment = view.previewFragment(at: point), let box = fragment.checkboxRect else { return nil }
            let frame = fragment.layoutFragmentFrame, p = view.textContainerPoint(point)
            guard box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -12, dy: -12).contains(p) else { return nil }
            return fragment.documentOffset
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

private extension UIViewController {
    /// The view controller in front, which is where an alert is put.
    var topPresented: UIViewController { presentedViewController?.topPresented ?? self }
}
