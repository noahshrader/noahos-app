import SwiftUI
import AppKit

/// The note as editable Markdown with a live preview: the text view's string is exactly the file's text, and what
/// shows is attributes only (`LivePreviewStyler`): headings, emphasis, lists, quotes and links look rendered, and the
/// Markdown characters appear while the caret is in the element being edited. There is no separate source mode.
/// TextKit 2 (never touch `.layoutManager`: it silently downgrades the view to TextKit 1).
/// One text view serves every note: switching notes rebinds it to the new editor and replaces its text, rather than
/// rebuilding the view.
struct EditorTextView: NSViewRepresentable {
    let editor: NoteEditor
    let header: AnyView   // above the first line, and scrolls with it
    /// The room between the view's side edges and the text container, to each side (the text starts that and a line's padding in).
    var textInset = EditorNSTextView.textInset
    /// How much of the top is taken by what the note runs up under (the window's top strip, or the right sidebar's heading too): the text starts below it.
    var topInset = WindowLayout.topStripHeight
    @Environment(\.typography) private var typography

    func makeNSView(context: Context) -> NSScrollView {
        let tv = Self.makeTextView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tv
        tv.delegate = context.coordinator
        context.coordinator.attach(to: tv)
        tv.onToggleTask = { [weak coordinator = context.coordinator] lineStart in coordinator?.toggleTask(atLineStart: lineStart) }
        tv.onToggleFold = { [weak coordinator = context.coordinator] key in coordinator?.toggleFold(key) }
        tv.onAttach = { [weak coordinator = context.coordinator, weak tv] files, index, scratch in
            guard let tv, let coordinator else { return }
            coordinator.attach(files, at: index, in: tv, scratch: scratch)
        }
        tv.onInsertLink = { [weak coordinator = context.coordinator] in coordinator?.editor.insertLink() }
        tv.onCleanUpFormatting = { [weak coordinator = context.coordinator] in coordinator?.editor.cleanUpFormatting() }
        tv.onClickBelowText = { [weak coordinator = context.coordinator, weak tv] in if let tv { coordinator?.clickedBelowText(in: tv) } }
        tv.onClickEmbed = { [weak coordinator = context.coordinator, weak tv] in if let tv { coordinator?.clickedEmbed(in: tv) } }
        tv.onFocusChange = { [weak coordinator = context.coordinator] focused in coordinator?.focusChanged(to: focused) }
        tv.onColumnWidthChange = { [weak coordinator = context.coordinator] width in coordinator?.columnWidthChanged(width) }
        context.coordinator.foldHover = tv.foldHover
        tv.onHoverChange = { [weak coordinator = context.coordinator, weak tv] keys in if let tv { coordinator?.redrawHeadings(keys, in: tv) } }
        tv.onCodeHover = { [weak coordinator = context.coordinator] offset in coordinator?.showCodeCopy(at: offset) }
        tv.onCopyCode = { [weak coordinator = context.coordinator] offset in coordinator?.copyCode(at: offset) }
        context.coordinator.editCells(of: tv)
        context.coordinator.editProperties(of: tv)
        tv.configureForMarkdown()   // every automatic substitution rewrites what the user typed: Markdown source must stay exactly as typed
        tv.drawsBackground = false
        tv.usesFindBar = true
        tv.textContainerInset = NSSize(width: textInset, height: 8)   // the height is the header's, see `EditorNSTextView.layout`
        tv.setAccessibilityLabel("Note text")
        scroll.drawsBackground = false
        // the note runs up under the window's top strip (its gradient and blur), and starts below it; the scroller is inset by the same content inset, so it starts
        // at the strip's edge, as the lists' do (a scroller inset of its own would be on top of it, and put the scroller a strip's height lower)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -topInset))
        editor.textView = tv
        return scroll
    }

    /// A TextKit 2 text view in the usual scroll-view arrangement: it grows with its text and follows the scroll view's width.
    private static func makeTextView() -> EditorNSTextView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        let tv = EditorNSTextView(frame: .zero, textContainer: container)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        return tv
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        let c = context.coordinator
        if c.editor !== editor { c.editor = editor; c.appliedLoad = -1; editor.textView = tv }
        c.useEmbeds(of: editor, in: tv)
        c.use(typography, in: tv)
        (tv as? EditorNSTextView)?.header = header
        if scroll.contentInsets.top != topInset {      // what is pinned over the top changed height (the heading was measured); a note at its top stays there
            let atTop = scroll.contentView.bounds.origin.y <= -scroll.contentInsets.top + 1
            scroll.contentInsets.top = topInset
            if atTop { scroll.contentView.scroll(to: NSPoint(x: 0, y: -topInset)); scroll.reflectScrolledClipView(scroll.contentView) }
        }
        if c.appliedLoad != editor.loadCount { c.show(in: scroll, keepingPosition: editor.keepsPositionOnLoad); c.appliedLoad = editor.loadCount }
        tv.isEditable = editor.status == .ready
        scroll.window?.isDocumentEdited = editor.isDirty
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    @MainActor final class Coordinator: StyledTextCoordinator<EditorNSTextView>, NSTextViewDelegate {
        var editor: NoteEditor
        var appliedLoad = -1
        init(_ editor: NoteEditor) {
            self.editor = editor
            super.init()
            reportFolds = { [weak self] folds in self?.editor.setFolds(folds) }
            styler.foldsDidChange = reportFolds   // editing a folded heading's text can change its key
        }

        override func textWasChanged(in tv: EditorNSTextView) {
            tv.window?.isDocumentEdited = true
            editor.textDidChange(propertiesShown: modelIsStale ? nil : styler.model.properties != nil)
            selectionDidChange(tv)
            tv.cells.tablesDidChange()
            tv.properties.propertiesDidChange()
        }

        /// The styler knows whether the note opens with properties, which changes the room above its text.
        override func noteWasStyled() {
            view?.opensWithProperties = styler.model.properties != nil
            super.noteWasStyled()
        }

        private var embedsEditor: ObjectIdentifier?
        private var embedsVersion = 0

        /// What the editor of the properties needs of the note: its properties, a way to change its text, and the value it is editing to be marked.
        func editProperties(of tv: EditorNSTextView) {
            tv.properties.block = { [weak self] in self?.currentProperties }
            tv.properties.apply = { [weak self] edit in self?.editor.apply(edit) }
            tv.properties.activeChanged = { [weak self, weak tv] row in
                guard let self, let storage = tv?.textStorage else { return }
                styler.setActiveProperty(row, in: storage)
            }
        }

        /// What the editor of a table's cells needs of the note: its tables, a way to change its text, and the cell it is editing to be marked.
        func editCells(of tv: EditorNSTextView) {
            tv.cells.tables = { [weak self] in self?.currentTables }
            tv.cells.apply = { [weak self] edit in self?.editor.apply(edit) }
            tv.cells.removeTable = { [weak self] start in
                guard let self, let edit = removal(ofTableAt: start) else { return }
                editor.apply(edit)
            }
            tv.cells.activeCellChanged = { [weak self, weak tv] active in
                guard let self, let storage = tv?.textStorage else { return }
                styler.setActiveCell(active, in: storage)
            }
        }

        /// Shows the files the note embeds, from where the editor says they are; and again when the vault's files change.
        /// (A note that is being opened is styled when it is shown.)
        func useEmbeds(of editor: NoteEditor, in tv: NSTextView) {
            showEmbeds(from: editor.embeds, displayScale: NSScreen.main?.backingScaleFactor ?? 2) { [weak tv] in tv?.needsDisplay = true }
            let id = ObjectIdentifier(editor)
            defer { embedsEditor = id; embedsVersion = editor.embedsVersion }
            if embedsEditor == id, embedsVersion != editor.embedsVersion { restyleObjectsSoon() }
        }

        /// A click below the last line: the caret goes to a blank line there, made if the last line has text (or is a picture).
        func clickedBelowText(in tv: NSTextView) {
            if let edit = Formatting.trailingBlankLine(in: tv.string) { editor.apply(edit) }
            else { tv.setSelectedRange(NSRange(location: tv.string.utf16.count, length: 0)) }
            tv.scrollRangeToVisible(tv.selectedRange())
        }

        /// A click on a picture or card that has selected it: if it is the last line of the note, a blank line is made under it
        /// (the picture stays selected, so that it can still be deleted), to write on after it.
        func clickedEmbed(in tv: NSTextView) {
            guard !modelIsStale else { return }
            let model = styler.model, last = model.lines.count - 1
            guard model.objectLines.contains(last), model.lineIndex(at: tv.selectedRange().location) == last,
                  let edit = Formatting.trailingBlankLine(in: tv.string) else { return }
            editor.apply(edit, selection: tv.selectedRange())
        }

        /// Files dropped or pasted: embedded where they were put, or after the object if that is in one.
        func attach(_ files: [URL], at index: Int, in tv: NSTextView, scratch: URL) {
            editor.attach(files, at: modelIsStale ? index : styler.model.placeOutsideObject(index), scratch: scratch)
        }

        /// Restyles the note in a new type scale (the reading size was changed).
        func use(_ typography: Typography, in tv: NSTextView) {
            defer { (tv as? EditorNSTextView)?.inlineCodeCaret.look = styler.inlineCode }   // also the first time, when the scale is the styler's own
            guard styler.typography != typography else { return }
            styler.typography = typography
            (tv as? EditorNSTextView)?.cells.typography = typography
            (tv as? EditorNSTextView)?.properties.typography = typography
            guard let storage = tv.textStorage else { return }
            styler.restyleAll(storage, selection: tv.selectedRange())
            noteWasStyled()
        }

        /// Shows the editor's text (open, or reload after an external change). Clears undo: it must not undo into another file's text.
        func show(in scroll: NSScrollView, keepingPosition: Bool) {
            let tv = scroll.documentView as! EditorNSTextView
            let origin = scroll.contentView.bounds.origin
            tv.cells.close(undoable: false)   // the text is not the one it was in
            tv.properties.close(undoable: false)
            load(from: editor.file, folded: editor.folds)
            defer { editor.didShowText() }
            if keepingPosition {
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            } else {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            selectionDidChange(tv)
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading else { return }
            textChanged()
        }

        // MARK: Caret

        /// Whether the caret is being moved by an arrow key, which is the one thing that steps over folded lines. It is set when
        /// the text view asks about the key's command, before it moves the caret, and ends with that run of the event loop.
        private var movingByArrow = false
        private static let arrows: Set<Selector> = [#selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
                                                    #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)),
                                                    #selector(NSResponder.moveBackward(_:)), #selector(NSResponder.moveForward(_:))]

        private func noteArrow(_ selector: Selector) {
            guard Self.arrows.contains(selector) else { return }
            movingByArrow = true
            DispatchQueue.main.async { [weak self] in self?.movingByArrow = false }
        }

        /// A caret never rests inside a marker that is not shown.
        func textView(_ tv: NSTextView, willChangeSelectionFromCharacterRanges old: [NSValue], toCharacterRanges new: [NSValue]) -> [NSValue] {
            guard !isLoading, !modelIsStale, new.count == 1, let target = new.first?.rangeValue, target.length == 0 else { return new }
            let from = old.first?.rangeValue.location ?? 0
            var caret = styler.model.restingCaret(target.location, from: from)
            if movingByArrow { caret = styler.caretOutOfFold(caret, from: from) }   // arrow keys skip what is folded away; typing does not
            return [NSValue(range: NSRange(location: caret, length: 0))]
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isLoading, let tv = notification.object as? NSTextView else { return }
            selectionDidChange(tv)
        }

        /// Shows the address of a link the caret is in, and tells the formatting controls where the caret is.
        private func selectionDidChange(_ tv: NSTextView) {
            let selection = tv.selectedRange()
            guard !modelIsStale else { return }
            openFold(hidingOffset: selection.location)   // a caret that ends up in what is folded away opens it
            styleSelection(selection)
            // the caret is never in the properties, whatever put it there (a click, a key, an undo)
            if selection.length == 0, styler.model.isInProperties(selection.location) {
                let rested = styler.model.restingCaret(selection.location, from: selection.location)
                if rested != selection.location { tv.setSelectedRange(NSRange(location: rested, length: 0)); return }
            }
            editor.formatting.selectionMoved(to: selection)
            editor.formatting.setFormat(styler.model.format(at: selection))
            (tv as? EditorNSTextView)?.hidesCaret = selection.length == 0 && styler.model.isObject(at: selection.location)
        }

        func toggleTask(atLineStart lineStart: Int) { editor.formatting.toggleChecked(atLineStart: lineStart) }

        /// Fragments are drawn once and kept until their text's attributes change, so a chevron that appears or goes with the
        /// pointer is drawn by styling its heading again.
        func redrawHeadings(_ keys: [String], in tv: NSTextView) {
            guard !modelIsStale, !tv.hasMarkedText(), let storage = tv.textStorage else { return }
            styler.restyleHeadings(keys, in: storage)
        }

        /// Files are LF-only (CR files open read-only), so pasted CR/CRLF is converted rather than letting it mix line endings in.
        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            // an embedded file has no text to type in, and the properties are only changed by their own editor (and by undo, which goes back to what they were)
            let isUndoing = tv.undoManager.map { $0.isUndoing || $0.isRedoing } == true
            if !modelIsStale, !isLoading, !isUndoing, (tv as? EditorNSTextView)?.properties.isWriting != true,
               styler.model.blocksEdit(in: range, replacement: replacementString ?? "") { NSSound.beep(); return false }
            if let typed = replacementString, !isUndoing, editor.formatting.intercept(typed: typed, at: range, in: tv) { return false }
            guard let s = replacementString, s.contains("\r") else { return true }
            let normalized = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            tv.insertText(normalized, replacementRange: range)
            return false
        }

        func textView(_ tv: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            return editor.follow(url)
        }

        /// Return continues lists, Backspace and Delete remove what the user sees (a line's hidden marker, a styled span's
        /// character) and never half a marker, Tab and Shift-Tab indent list items, Down and Right leave a code block by making
        /// a line below it, and Up, Left and Backspace at the very start of the text go on up to the title.
        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            noteArrow(selector)
            let sel = tv.selectedRange()
            let edit: TextEdit?
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                edit = sel.length == 0 ? Formatting.returnKey(in: tv.string, caret: sel.location, model: modelIsStale ? nil : styler.model) : nil
            case #selector(NSResponder.deleteBackward(_:)):
                if let textStart = caretAtTextStart() { editor.backspaceIntoTitle(textStart: textStart); return true }   // the first line is the title's
                edit = sel.length == 0 && !modelIsStale ? styler.model.backspace(at: sel.location, in: tv.string) : nil
            case #selector(NSResponder.moveUp(_:)):
                if sel.length == 0, !modelIsStale, styler.model.lineIndex(at: sel.location) == styler.model.lineIndex(at: styler.model.textStart),
                   tv.visualLine(of: sel.location).isFirst { editor.focusTitle(); return true }
                edit = nil
            case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
                if sel.length == 0, !modelIsStale, sel.location == styler.model.restingCaret(0, from: 1) { editor.focusTitle(); return true }
                edit = nil
            case #selector(NSResponder.deleteForward(_:)):
                edit = sel.length == 0 && !modelIsStale ? styler.model.deleteForward(at: sel.location, in: tv.string) : nil
            case #selector(NSResponder.moveDown(_:)):
                edit = sel.length == 0 && !modelIsStale ? styler.model.lineBelowCodeBlock(from: sel.location, onLastVisualLine: tv.visualLine(of: sel.location).isLast) : nil
            case #selector(NSResponder.moveRight(_:)):
                edit = sel.length == 0 && !modelIsStale ? styler.model.lineBelowCodeBlock(from: sel.location, atEndOfLine: true) : nil
            case #selector(NSResponder.insertTab(_:)):
                edit = Formatting.indent(.deeper, in: tv.string, selection: sel)
            case #selector(NSResponder.insertBacktab(_:)):
                edit = Formatting.indent(.shallower, in: tv.string, selection: sel)
            default:
                edit = nil
            }
            guard let edit else { return false }
            editor.apply(edit)
            return true
        }
    }
}
