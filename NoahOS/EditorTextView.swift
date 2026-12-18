import SwiftUI
import AppKit

extension NSTextView {
    /// Whether the caret is on the first and on the last of the lines its paragraph is laid out in (a long line wraps onto several).
    func visualLine(of offset: Int) -> (isFirst: Bool, isLast: Bool) {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: offset),
              let fragment = layout.textLayoutFragment(for: location), let first = fragment.textLineFragments.first,
              let last = fragment.textLineFragments.last else { return (true, true) }
        let inParagraph = offset - content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        return (inParagraph < NSMaxRange(first.characterRange) || first === last, inParagraph >= last.characterRange.location)
    }
}

extension NSTextView {
    /// Plain text with Markdown in it: nothing is rewritten as it is typed (quotes, dashes, links, spelling), and undo is on.
    func configureForMarkdown() {
        isRichText = false              // plain text in, plain text out
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
    }
}

/// The text view. Its additions: a click on a task's checkbox toggles the task, and one on a heading's chevron folds the
/// heading, instead of moving the caret; and a header (the
/// note's title) that is part of the document, so that it scrolls away with the text.
final class EditorNSTextView: NSTextView {
    var onToggleTask: ((_ lineStart: Int) -> Void)?
    var onToggleFold: ((_ key: String) -> Void)?
    /// Files were dropped on the note or pasted into it (`IncomingFiles`), to be brought in and embedded at a place in the text,
    /// not written in it as text; `scratch` is where those made for this are, to be removed when they are in.
    var onAttach: ((_ files: [URL], _ index: Int, _ scratch: URL) -> Void)?
    /// A click in the empty space below the last line, which wants a blank line to write on.
    var onClickBelowText: (() -> Void)?
    var onInsertLink: (() -> Void)?
    var onCleanUpFormatting: (() -> Void)?
    /// A click on a picture or card, once the click has selected it.
    var onClickEmbed: (() -> Void)?
    /// The width the text has, told whenever it changes: the room a picture embedded in the note has.
    var onColumnWidthChange: ((_ width: CGFloat) -> Void)?
    private var columnWidth: CGFloat = 0
    /// Editing the text of a table's cells, in place.
    let cells = TableCellEditing()
    /// Editing a note's properties, in place.
    let properties = PropertyEditing()
    /// The heading the pointer is over; its fragment draws its chevron while it is.
    let foldHover = FoldHover()
    /// The pointer left one heading and/or reached another (their keys), so they are to be drawn again.
    var onHoverChange: ((_ keys: [String]) -> Void)?
    /// The room left of the text, in which a heading's chevron sits (the text container's inset, not counting its line padding).
    static let textInset = PreviewFragment.gutter

    /// Whether the caret is not drawn: it is in an embedded file, which is what is selected there, not text. TextKit 2 draws the
    /// caret as an `NSTextInsertionIndicator` (a public view, somewhere below this one) and, in places, with `drawInsertionPoint`:
    /// both are covered.
    var hidesCaret = false {
        didSet { if hidesCaret != oldValue { applyCaretVisibility() } }
    }

    /// The caret TextKit 2 draws, a view of its own (it is a sibling of the text, not under it).
    private var caretIndicator: NSTextInsertionIndicator? {
        func indicator(in view: NSView) -> NSTextInsertionIndicator? {
            if let found = view as? NSTextInsertionIndicator { return found }
            return view.subviews.lazy.compactMap(indicator(in:)).first
        }
        return indicator(in: self) ?? enclosingScrollView.flatMap(indicator(in:))
    }

    private func applyCaretVisibility() {
        caretIndicator?.displayMode = hidesCaret ? .hidden : .automatic
    }

    /// Inline code asked for at an empty caret: its box, and the caret in it.
    private(set) lazy var inlineCodeCaret = InlineCodeCaret(in: self)

    override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
        super.updateInsertionPointStateAndRestartTimer(restartFlag)
        if hidesCaret { applyCaretVisibility() }
        inlineCodeCaret.follow(caretIndicator)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        inlineCodeCaret.drawWaitingBox()
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        if !hidesCaret { super.drawInsertionPoint(in: rect, color: color, turnedOn: flag) }
    }

    private let headerHost = NSHostingController(rootView: AnyView(EmptyView()))
    /// The room between the header and the first line of text.
    static let headerGap: CGFloat = 8
    /// The room above a note's properties box, between it and the header, and the same under it, between it and the text.
    static let propertiesGap = PropertiesLook.gap
    /// Whether the note opens with its properties as a box, which changes the room above the text.
    var opensWithProperties = false { didSet { if opensWithProperties != oldValue { needsLayout = true } } }

    var header: AnyView {
        get { headerHost.rootView }
        set { headerHost.rootView = newValue; needsLayout = true }
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        headerHost.view.autoresizingMask = [.width]
        addSubview(headerHost.view)
        cells.host = self
        properties.host = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The header sits at the top of the document and the text starts below it.
    override func layout() {
        super.layout()
        let height = headerHost.sizeThatFits(in: NSSize(width: bounds.width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        headerHost.view.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        let inset = NSSize(width: textContainerInset.width, height: height + (opensWithProperties ? Self.propertiesGap : Self.headerGap))
        if textContainerInset != inset { textContainerInset = inset }
        fillViewport()
        cells.reposition()
        properties.reposition()
        if let container = textContainer {
            let width = (container.size.width - 2 * container.lineFragmentPadding).rounded(.down)
            if width != columnWidth { columnWidth = width; onColumnWidthChange?(width) }
        }
    }

    /// The text view is never shorter than the room it is shown in, so that a click in the empty space below a short note is a
    /// click in the note.
    private func fillViewport() {
        guard let scroll = enclosingScrollView else { return }
        let height = (scroll.contentView.frame.height - scroll.contentInsets.top - scroll.contentInsets.bottom).rounded(.down)
        guard minSize.height != height else { return }
        minSize.height = height
        if frame.height < height { setFrameSize(NSSize(width: frame.width, height: height)) }
    }

    /// Whether a click is below the last line, in the space the text view has under its text. For a note that ends with a
    /// picture or card, that is below the picture itself, not below the little gap its line has under it.
    private func isBelowText(_ event: NSEvent) -> Bool {
        guard let layout = textLayoutManager else { return false }
        var bottom = layout.usageBoundsForTextContainer.maxY
        if !string.hasSuffix("\n") {
            layout.enumerateTextLayoutFragments(from: layout.documentRange.endLocation, options: [.reverse, .ensuresLayout]) { fragment in
                if let rect = (fragment as? PreviewFragment)?.embedRect { bottom = fragment.layoutFragmentFrame.minY + rect.maxY }
                return false
            }
        }
        return convert(event.locationInWindow, from: nil).y > bottom + textContainerOrigin.y
    }

    /// The text's menu, with Insert Link, Clean Up Formatting and what is the properties': on a name, to remove the property; in the box, to add one; and
    /// anywhere, to enable the note's properties or disable them.
    override func menu(for event: NSEvent) -> NSMenu? {
        let hit = propertiesHit(at: event)
        // the text's own menu selects what it was asked for under the pointer, which in the properties is some of their hidden text
        let selection = selectedRange()
        guard let menu = super.menu(for: event) else { return nil }
        if hit != nil, selectedRange() != selection { setSelectedRange(selection) }
        var items: [NSMenuItem] = []
        if hit == nil, isEditable {
            items.append(menuItem("Insert Link…") { [weak self] in self?.onInsertLink?() })
            items.append(menuItem("Clean Up Formatting") { [weak self] in self?.onCleanUpFormatting?() })
        }
        let change = properties.change
        if let hit, change == .remove {
            if hit.inNames { items.append(menuItem("Remove Property") { [weak self] in self?.properties.remove(row: hit.row) }) }
            let available = properties.available
            if !available.isEmpty {
                let add = NSMenuItem(title: "Add Property", action: nil, keyEquivalent: "")
                add.submenu = NSMenu()
                for definition in available {
                    add.submenu?.addItem(menuItem(definition.label) { [weak self] in self?.properties.add(definition) })
                }
                items.append(add)
            }
        }
        if let change { items.append(menuItem(change.title) { [weak self] in self?.properties.perform(change) }) }
        guard !items.isEmpty else { return menu }
        menu.insertItem(.separator(), at: 0)
        for item in items.reversed() { menu.insertItem(item, at: 0) }
        return menu
    }

    private func menuItem(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action   // the item holds its target weakly
        return item
    }

    /// A right click on the properties shows the menu and selects nothing: they are not text, and the text's own right click would
    /// select what is under it, which is all of them.
    override func rightMouseDown(with event: NSEvent) {
        guard propertiesHit(at: event) != nil, let menu = menu(for: event) else { super.rightMouseDown(with: event); return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func mouseDown(with event: NSEvent) {
        if let row = propertiesHit(at: event)?.row {   // the properties are not text: a click is on a value, or on nothing, and never a caret
            if isEditable { properties.edit(row: row, caret: .point(event.locationInWindow)) }
            return
        }
        if let lineStart = taskLineStart(at: event) { onToggleTask?(lineStart); return }
        if let key = chevronKey(at: event) { onToggleFold?(key); return }
        if event.clickCount == 2, let url = embeddedFile(at: event) { AttachmentOpener.open(url); return }   // the first click put the caret in its line
        if isEditable, event.clickCount == 1, let hit = tableCell(at: event) { cells.edit(hit.cell, ofTableAt: hit.table, caret: .point(event.locationInWindow)); return }
        if isEditable, isBelowText(event) { window?.makeFirstResponder(self); onClickBelowText?(); return }
        let onEmbed = event.clickCount == 1 && embedFragment(at: event) != nil
        let shown = shownTop()
        super.mouseDown(with: event)
        keep(shown)
        if onEmbed { onClickEmbed?() }
    }

    /// The first line that is shown, and how far below the top of what is shown it starts. TextKit 2 only knows how tall the text above
    /// what is shown is by estimate until it has laid it out, and a click that restyles the lines the caret leaves and enters makes it
    /// measure that text again, which moves what is shown under a note that was not scrolled.
    private func shownTop() -> (location: any NSTextLocation, y: CGFloat)? {
        guard let layout = textLayoutManager, let top = shownTopEdge,
              let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: top - textContainerOrigin.y)) else { return nil }
        return (fragment.rangeInElement.location, fragment.layoutFragmentFrame.minY + textContainerOrigin.y - top)
    }

    /// The top of what is shown, in this view's coordinates (below the strip the note runs up under).
    private var shownTopEdge: CGFloat? {
        enclosingScrollView.map { $0.contentView.bounds.origin.y + $0.contentInsets.top }
    }

    /// Scrolls so that the line is where it was below the top of what is shown, if measuring again moved it.
    private func keep(_ shown: (location: any NSTextLocation, y: CGFloat)?) {
        guard let shown, let layout = textLayoutManager, let scroll = enclosingScrollView, let top = shownTopEdge else { return }
        // where the line is now is only known once the text above it has been laid out again
        if let above = NSTextRange(location: layout.documentRange.location, end: shown.location) { layout.ensureLayout(for: above) }
        guard let fragment = layout.textLayoutFragment(for: shown.location) else { return }
        let moved = fragment.layoutFragmentFrame.minY + textContainerOrigin.y - top - shown.y
        guard abs(moved) >= 0.5 else { return }
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.origin.x, y: scroll.contentView.bounds.origin.y + moved))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isEditable, let incoming = IncomingFiles(sender.draggingPasteboard) else { return super.performDragOperation(sender) }
        take(incoming, at: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)))
        return true
    }

    override func paste(_ sender: Any?) {
        guard let incoming = IncomingFiles(.general) else { return super.paste(sender) }
        take(incoming, at: selectedRange().location)
    }

    private func take(_ incoming: IncomingFiles, at index: Int) {
        let scratch = IncomingFiles.scratchFolder()
        incoming.receive(into: scratch) { [weak self] files in self?.onAttach?(files, index, scratch) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        setHover(foldableFragment(at: event))
        showsArrowOverControl(at: event)
    }

    /// The text view sets the I-beam whenever the pointer enters or moves in its text, so a click target that is not text says so afterwards.
    override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        showsArrowOverControl(at: event)
    }

    /// A checkbox or a heading's chevron is a button: the arrow, not the text cursor.
    private func showsArrowOverControl(at event: NSEvent) {
        if taskLineStart(at: event) != nil || chevronKey(at: event) != nil { NSCursor.arrow.set() }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHover(nil)
    }

    private func setHover(_ fragment: PreviewFragment?) {
        guard foldHover.key != fragment?.foldKey else { return }
        let before = foldHover.key
        foldHover.key = fragment?.foldKey
        onHoverChange?([before, foldHover.key].compactMap { $0 })
    }

    private func point(for event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
    }

    /// The foldable heading's fragment the pointer is on, anywhere along the heading's lines and in the margin beside them.
    private func foldableFragment(at event: NSEvent) -> PreviewFragment? {
        guard let fragment = textLayoutManager?.textLayoutFragment(for: point(for: event)) as? PreviewFragment, fragment.foldKey != nil else { return nil }
        return fragment
    }

    private func chevronKey(at event: NSEvent) -> String? {
        guard let fragment = foldableFragment(at: event), let box = fragment.chevronRect else { return nil }
        let frame = fragment.layoutFragmentFrame, p = point(for: event)
        return box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -3, dy: -3).contains(p) ? fragment.foldKey : nil
    }

    /// The fragment of the picture or card under the pointer.
    private func embedFragment(at event: NSEvent) -> PreviewFragment? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let rect = fragment.embedRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        return rect.offsetBy(dx: frame.minX, dy: frame.minY).contains(p) ? fragment : nil
    }

    /// The property under the pointer: anywhere along its row, and in the room round the rows, for the nearest; and whether the pointer
    /// is on its name.
    private func propertiesHit(at event: NSEvent) -> (row: Int, inNames: Bool)? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let look = fragment.propertiesLook, let box = fragment.propertiesRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        let inBox = CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY)
        return look.row(at: inBox).map { ($0, look.isInNames(inBox)) }
    }

    /// The cell of a table under the pointer, and the offset of its table's first character.
    private func tableCell(at event: NSEvent) -> (table: Int, cell: TableLook.Cell)? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let look = fragment.tableLook,
              let box = fragment.tableRect, let content = textContentStorage else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard let cell = look.cell(at: CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY)) else { return nil }
        return (content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location), cell)
    }

    /// Edits `cell` of the table that has the character at `offset` in it or at its end.
    func editCell(_ cell: TableLook.Cell, ofTableContaining offset: Int) {
        guard let block = cells.tables()?.first(where: { NSLocationInRange(offset, $0.range) || offset == NSMaxRange($0.range) }) else { return }
        cells.edit(cell, ofTableAt: block.range.location, caret: .end)
    }

    /// The file whose picture or card is under the pointer.
    private func embeddedFile(at event: NSEvent) -> URL? { embedFragment(at: event)?.embedLook?.url }

    private func taskLineStart(at event: NSEvent) -> Int? {
        guard let layout = textLayoutManager, let content = textContentStorage else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        guard let fragment = layout.textLayoutFragment(for: point) as? PreviewFragment, let box = fragment.checkboxRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -3, dy: -3).contains(point) else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }
}

/// The note as editable Markdown with a live preview: the text view's string is exactly the file's text, and what
/// shows is attributes only (`LivePreviewStyler`): headings, emphasis, lists, quotes and links look rendered, and the
/// Markdown characters appear while the caret is in the element being edited. There is no separate source mode.
/// TextKit 2 (never touch `.layoutManager`: it silently downgrades the view to TextKit 1).
/// One text view serves every note: switching notes rebinds it to the new editor and replaces its text, rather than
/// rebuilding the view.
struct EditorTextView: NSViewRepresentable {
    let editor: NoteEditor
    let header: AnyView   // above the first line, and scrolls with it
    @Environment(\.typography) private var typography

    func makeNSView(context: Context) -> NSScrollView {
        let tv = Self.makeTextView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tv
        tv.delegate = context.coordinator
        tv.textLayoutManager?.delegate = context.coordinator
        tv.textContentStorage?.delegate = context.coordinator
        tv.onToggleTask = { [weak coordinator = context.coordinator] lineStart in coordinator?.toggleTask(atLineStart: lineStart) }
        tv.onToggleFold = { [weak coordinator = context.coordinator, weak tv] key in if let tv { coordinator?.toggleFold(key, in: tv) } }
        tv.onAttach = { [weak coordinator = context.coordinator, weak tv] files, index, scratch in
            guard let tv, let coordinator else { return }
            coordinator.attach(files, at: index, in: tv, scratch: scratch)
        }
        tv.onInsertLink = { [weak coordinator = context.coordinator] in coordinator?.editor.insertLink() }
        tv.onCleanUpFormatting = { [weak coordinator = context.coordinator] in coordinator?.editor.cleanUpFormatting() }
        tv.onClickBelowText = { [weak coordinator = context.coordinator, weak tv] in if let tv { coordinator?.clickedBelowText(in: tv) } }
        tv.onClickEmbed = { [weak coordinator = context.coordinator, weak tv] in if let tv { coordinator?.clickedEmbed(in: tv) } }
        tv.onColumnWidthChange = { [weak coordinator = context.coordinator, weak tv] width in if let tv { coordinator?.columnWidthChanged(width, in: tv) } }
        context.coordinator.foldHover = tv.foldHover
        tv.onHoverChange = { [weak coordinator = context.coordinator, weak tv] keys in if let tv { coordinator?.redrawHeadings(keys, in: tv) } }
        context.coordinator.editCells(of: tv)
        context.coordinator.editProperties(of: tv)
        context.coordinator.observeEdits(of: tv)
        tv.configureForMarkdown()   // every automatic substitution rewrites what the user typed: Markdown source must stay exactly as typed
        tv.drawsBackground = false
        tv.usesFindBar = true
        tv.textContainerInset = NSSize(width: EditorNSTextView.textInset, height: 8)   // the height is the header's, see `EditorNSTextView.layout`
        tv.setAccessibilityLabel("Note text")
        scroll.drawsBackground = false
        // the note runs up under the window's top strip (its gradient and blur), and starts below it
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: WindowLayout.topStripHeight, left: 0, bottom: 0, right: 0)
        scroll.scrollerInsets = NSEdgeInsets(top: WindowLayout.topStripHeight, left: 0, bottom: 0, right: 0)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -WindowLayout.topStripHeight))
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
        if c.appliedLoad != editor.loadCount { c.show(editor.text, in: scroll, keepingPosition: editor.keepsPositionOnLoad); c.appliedLoad = editor.loadCount }
        tv.isEditable = editor.status == .ready
        scroll.window?.isDocumentEdited = editor.isDirty
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate, NSTextLayoutManagerDelegate, NSTextContentStorageDelegate {
        var editor: NoteEditor
        var appliedLoad = -1
        private var isLoading = false
        private let styler = LivePreviewStyler()
        /// Where the text changed since it was last styled.
        private var pending = PendingEdit.none
        private var modelIsStale: Bool { pending != .none }   // the styler's model does not describe the text yet
        private var changeVersion = 0, handledVersion = 0
        private var editObserver: NSObjectProtocol?
        var foldHover: FoldHover?
        init(_ editor: NoteEditor) {
            self.editor = editor
            super.init()
            styler.foldsDidChange = { [weak self] folds in self?.editor.setFolds(folds) }
        }
        deinit { if let editObserver { NotificationCenter.default.removeObserver(editObserver) } }

        /// AppKit sends no "text changed" notification when the undo manager undoes or redoes an edit, so the text view's
        /// delegate would never hear of it. Every change to the characters passes through the text storage, which does
        /// announce it: a change that `textDidChange` has not already handled is handled right after.
        func observeEdits(of tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            editObserver = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main) { [weak self, weak tv] _ in
                MainActor.assumeIsolated {
                    guard let self, let tv, !self.isLoading, storage.editedMask.contains(.editedCharacters) else { return }
                    self.pending.record(storage.editedRange)
                    self.changeVersion += 1
                    let version = self.changeVersion
                    DispatchQueue.main.async { if self.handledVersion < version { self.textChanged(tv) } }
                }
            }
        }

        func textContentStorage(_ storage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
            guard let text = storage.textStorage, let paragraph = styler.paragraphForLayout(range, of: text) else { return nil }
            return NSTextParagraph(attributedString: paragraph)
        }

        func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
            let fragment = PreviewFragment(textElement: textElement, range: textElement.elementRange)
            fragment.hover = foldHover
            return fragment
        }

        private var embedsEditor: ObjectIdentifier?
        private var embedsVersion = 0
        private var restylesEmbeds = false

        /// What the editor of the properties needs of the note: its properties, a way to change its text, and the value it is editing to be marked.
        func editProperties(of tv: EditorNSTextView) {
            tv.properties.block = { [weak self] in self.flatMap { $0.modelIsStale ? nil : $0.styler.model.properties } }
            tv.properties.apply = { [weak self] edit in self?.editor.apply(edit) }
            tv.properties.activeChanged = { [weak self, weak tv] row in
                guard let self, let storage = tv?.textStorage else { return }
                styler.setActiveProperty(row, in: storage)
            }
        }

        /// What the editor of a table's cells needs of the note: its tables, a way to change its text, and the cell it is editing to be marked.
        func editCells(of tv: EditorNSTextView) {
            tv.cells.tables = { [weak self] in self.flatMap { $0.modelIsStale ? nil : $0.styler.model.tables } }
            tv.cells.apply = { [weak self] edit in self?.editor.apply(edit) }
            tv.cells.removeTable = { [weak self] start in
                guard let self, !modelIsStale else { return }
                editor.apply(styler.model.removal(ofObject: styler.model.lineIndex(at: start)))
            }
            tv.cells.activeCellChanged = { [weak self, weak tv] active in
                guard let self, let storage = tv?.textStorage else { return }
                styler.setActiveCell(active, in: storage)
            }
        }

        /// Shows the files the note embeds, from where the editor says they are; and again when the vault's files change.
        /// (A note that is being opened is styled when it is shown.)
        func useEmbeds(of editor: NoteEditor, in tv: NSTextView) {
            styler.embeds = editor.embeds
            styler.displayScale = NSScreen.main?.backingScaleFactor ?? 2
            styler.redraw = { [weak tv] in tv?.needsDisplay = true }
            let id = ObjectIdentifier(editor)
            defer { embedsEditor = id; embedsVersion = editor.embedsVersion }
            if embedsEditor == id, embedsVersion != editor.embedsVersion { restyleEmbeds(in: tv) }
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

        func columnWidthChanged(_ width: CGFloat, in tv: NSTextView) {
            styler.columnWidth = width
            restyleEmbeds(in: tv)
        }

        /// Makes the embedded files again, once the pass that asked for it is over (the text's width changes during a layout).
        private func restyleEmbeds(in tv: NSTextView) {
            guard !restylesEmbeds else { return }
            restylesEmbeds = true
            DispatchQueue.main.async { [weak self, weak tv] in
                guard let self, let tv else { return }
                restylesEmbeds = false
                guard !modelIsStale, !tv.hasMarkedText(), let storage = tv.textStorage else { return }
                styler.restyleObjects(in: storage)
            }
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
            noteWasStyled(in: tv)
        }

        /// Replaces the whole buffer (open, or reload after an external change). Clears undo: it must not undo into another file's text.
        func show(_ text: String, in scroll: NSScrollView, keepingPosition: Bool) {
            let tv = scroll.documentView as! NSTextView
            let origin = scroll.contentView.bounds.origin, selected = tv.selectedRange()
            (tv as? EditorNSTextView)?.cells.close(undoable: false)   // the text is not the one it was in
            (tv as? EditorNSTextView)?.properties.close(undoable: false)
            isLoading = true
            tv.string = text
            let caret = keepingPosition ? NSRange(location: min(editor.position(afterLoad: selected.location), (text as NSString).length), length: 0) : NSRange(location: 0, length: 0)
            tv.setSelectedRange(caret)
            if let storage = tv.textStorage { styler.restyleAll(storage, selection: tv.selectedRange(), folded: editor.folds) }
            pending = .none; handledVersion = changeVersion
            noteWasStyled(in: tv)
            tv.undoManager?.removeAllActions()
            isLoading = false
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

        /// Styles what changed. Never mid-IME composition: the marked text must stay as the input method has it.
        private func restyle(_ tv: NSTextView) {
            guard !tv.hasMarkedText(), let storage = tv.textStorage else { return }
            styler.textChanged(storage, selection: tv.selectedRange(), edited: pending.range)
            pending = .none
            noteWasStyled(in: tv)
        }

        /// The note was styled: what the styler now knows of it that the text view needs, which is what typed text looks like at the caret
        /// and whether the note opens with properties.
        private func noteWasStyled(in tv: NSTextView) {
            (tv as? EditorNSTextView)?.opensWithProperties = styler.model.properties != nil
            refreshTypingAttributes(of: tv)
        }

        /// What typed text looks like at the caret: the surrounding text's style, never a hidden marker's.
        private func refreshTypingAttributes(of tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            tv.typingAttributes = styler.typingAttributes(in: storage, caret: tv.selectedRange().location)
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading, let tv = notification.object as? NSTextView else { return }
            textChanged(tv)
        }

        private func textChanged(_ tv: NSTextView) {
            handledVersion = changeVersion
            restyle(tv)
            tv.window?.isDocumentEdited = true
            editor.textDidChange()
            selectionDidChange(tv)
            (tv as? EditorNSTextView)?.cells.tablesDidChange()
            (tv as? EditorNSTextView)?.properties.propertiesDidChange()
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
            guard !modelIsStale, let storage = tv.textStorage else { return }
            // a caret that ends up in what is folded away (typing after a folded heading, a search hit, a jump to a heading) opens it
            if let fold = styler.fold(hidingOffset: selection.location) { setFolds(styler.folded.subtracting([fold.key]), in: tv) }
            if !tv.hasMarkedText() {
                styler.selectionChanged(storage, to: selection)
                refreshTypingAttributes(of: tv)
            }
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

        /// The chevron beside a heading was clicked.
        func toggleFold(_ key: String, in tv: NSTextView) {
            guard !modelIsStale else { return }
            var next = styler.folded
            if next.remove(key) == nil { next.insert(key) }
            setFolds(next, in: tv)
            // a caret left inside what is now folded away goes to the end of its heading
            let caret = tv.selectedRange().location
            if let fold = styler.fold(hidingOffset: caret) { tv.setSelectedRange(NSRange(location: NSMaxRange(styler.model.lines[fold.line].range), length: 0)) }
        }

        /// Folds exactly these headings, and saves them with the note. Keys of headings that are gone are dropped.
        private func setFolds(_ folds: Set<String>, in tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let kept = styler.model.foldKeys(in: folds)
            styler.setFolded(kept, in: storage)
            editor.setFolds(kept)
        }

        /// Files are LF-only (CR files open read-only), so pasted CR/CRLF is converted rather than letting it mix line endings in.
        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            // an embedded file has no text to type in, and the properties are only changed by their own editor (and by undo, which goes back to what they were)
            let isUndoing = tv.undoManager.map { $0.isUndoing || $0.isRedoing } == true
            if !modelIsStale, !isLoading, !isUndoing, (tv as? EditorNSTextView)?.properties.isWriting != true,
               styler.model.blocksEdit(in: range, replacement: replacementString ?? "") { NSSound.beep(); return false }
            if let typed = replacementString, !isUndoing, editor.formatting.typeStyled(typed, at: range, in: tv) { return false }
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
                edit = sel.length == 0 ? Formatting.returnKey(in: tv.string, caret: sel.location) : nil
            case #selector(NSResponder.deleteBackward(_:)):
                if sel.length == 0, !modelIsStale, !tv.hasMarkedText(), sel.location == styler.model.textStart { editor.backspaceIntoTitle(textStart: sel.location); return true }   // the first line is the title's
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
