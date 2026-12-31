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

/// A text view of Markdown source, which nothing rewrites: not as it is typed (`configureForMarkdown`), and not once it is written, by the Edit
/// menu's Substitutions (a toggle, the panel's Replace All) or Check Document Now, which would turn a note's `---` fences into `—` and its
/// straight quotes into curly ones, so that its properties and code stop being what they were. Every text view that edits a note's text is one.
class MarkdownSourceTextView: NSTextView {
    override var enabledTextCheckingTypes: NSTextCheckingTypes { get { 0 } set {} }
    override func checkTextInDocument(_ sender: Any?) {}
    override func checkTextInSelection(_ sender: Any?) {}
}

/// The text view. Its additions: a click on a task's checkbox toggles the task, and one on a heading's chevron folds the
/// heading, instead of moving the caret; and a header (the
/// note's title) that is part of the document, so that it scrolls away with the text.
final class EditorNSTextView: MarkdownSourceTextView {
    var onToggleTask: ((_ lineStart: Int) -> Void)?
    var onToggleFold: ((_ key: String) -> Void)?
    /// Files were dropped on the note or pasted into it (`IncomingFiles`), to be brought in and embedded at a place in the text,
    /// not written in it as text; `scratch` is where those made for this are, to be removed when they are in.
    var onAttach: ((_ files: [URL], _ index: Int, _ scratch: URL) -> Void)?
    /// A click in the empty space below the last line, which wants a blank line to write on.
    var onClickBelowText: (() -> Void)?
    /// A link's sheet, for the link at an offset or, with none, for the selection (`NoteEditor.editLink(at:)`), and a link taken away.
    var onEditLink: ((Int?) -> Void)?
    var onRemoveLink: ((Int) -> Void)?
    var onCleanUpFormatting: (() -> Void)?
    var onExportPDF: (() -> Void)?
    /// A click on a picture or card, once the click has selected it.
    var onClickEmbed: (() -> Void)?
    /// The text view became, or stopped being, the first responder.
    var onFocusChange: ((_ focused: Bool) -> Void)?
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
    /// The pointer is over a line of a code block (its offset) or over none (nil): the block's copy button shows while it is over it.
    var onCodeHover: ((_ offset: Int?) -> Void)?
    /// A code block's copy button was clicked (the offset of the line that holds it).
    var onCopyCode: ((_ offset: Int) -> Void)?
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

    /// The view is given its header again whenever the note's state is (every autosave among them): the text is laid out again only if the header's height changed.
    var header: AnyView {
        get { headerHost.rootView }
        set {
            headerHost.rootView = newValue
            if headerHeight != headerHost.view.frame.height { needsLayout = true }
        }
    }

    private var headerHeight: CGFloat {
        headerHost.sizeThatFits(in: NSSize(width: bounds.width, height: .greatestFiniteMagnitude)).height.rounded(.up)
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
        let height = headerHeight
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

    /// The text's menu, with Insert Link (Edit Link and Remove Link on a link), Clean Up Formatting and what is the properties': on a name, to remove the property; in the box, to add one; and
    /// anywhere, to enable the note's properties or disable them, and to export the note as a PDF.
    override func menu(for event: NSEvent) -> NSMenu? {
        let hit = propertiesHit(at: event)
        // the text's own menu selects what it was asked for under the pointer, which in the properties is some of their hidden text
        let selection = selectedRange()
        guard let menu = super.menu(for: event) else { return nil }
        if hit != nil, selectedRange() != selection { setSelectedRange(selection) }
        var items: [NSMenuItem] = []
        if hit == nil, isEditable {
            let place = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            if Formatting.linkParts(in: string, selection: NSRange(location: place, length: 0)) != nil {
                items.append(menuItem("Edit Link…") { [weak self] in self?.onEditLink?(place) })
                items.append(menuItem("Remove Link") { [weak self] in self?.onRemoveLink?(place) })
            } else {
                items.append(menuItem("Insert Link…") { [weak self] in self?.onEditLink?(nil) })
            }
            items.append(menuItem("Clean Up Formatting") { [weak self] in self?.onCleanUpFormatting?() })
        }
        let change = properties.change
        if let hit, change == .remove {
            if !hit.inNames, hit.link != nil, let row = hit.row { items.append(menuItem("Edit URL") { [weak self] in self?.properties.edit(row: row, caret: .end) }) }
            if hit.inNames, let row = hit.row { items.append(menuItem("Remove Property") { [weak self] in self?.properties.remove(row: row) }) }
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
        items.append(menuItem(NotePDF.menuTitle) { [weak self] in self?.onExportPDF?() })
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

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocusChange?(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocusChange?(false) }
        return resigned
    }

    override func mouseDown(with event: NSEvent) {
        if let hit = propertiesHit(at: event) {   // the properties are not text: a click is on a value, or on nothing, and never a caret
            if let url = hit.link { NSWorkspace.shared.open(url); return }   // a link opens; the room beside it edits the value
            if isEditable, let row = hit.row { properties.edit(row: row, caret: .point(event.locationInWindow)) }
            return
        }
        if let lineStart = taskLineStart(at: event) { onToggleTask?(lineStart); return }
        if let key = chevronKey(at: event) { onToggleFold?(key); return }
        if let offset = copyButtonOffset(at: event) { onCopyCode?(offset); return }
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
        onCodeHover?(codeBlockOffset(at: event))
        showsArrowOverControl(at: event)
    }

    /// The text view sets the I-beam whenever the pointer enters or moves in its text, so a click target that is not text says so afterwards.
    override func cursorUpdate(with event: NSEvent) {
        super.cursorUpdate(with: event)
        showsArrowOverControl(at: event)
    }

    /// A checkbox, a heading's chevron or a code block's copy button is a button: the arrow, not the text cursor. So is the room round the properties' box,
    /// which is not text either, and a link in them is the hand.
    private func showsArrowOverControl(at event: NSEvent) {
        let hit = propertiesHit(at: event)
        if hit?.link != nil { NSCursor.pointingHand.set(); return }   // a link in the properties opens on a click
        if hit.map({ $0.row == nil }) == true || taskLineStart(at: event) != nil || chevronKey(at: event) != nil || copyButtonOffset(at: event) != nil { NSCursor.arrow.set() }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHover(nil)
        onCodeHover?(nil)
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

    /// The offset of the line of a code block that the pointer is on.
    private func codeBlockOffset(at event: NSEvent) -> Int? {
        guard let fragment = textLayoutManager?.textLayoutFragment(for: point(for: event)) as? PreviewFragment, fragment.isInCodeBlock else { return nil }
        return fragment.documentOffset
    }

    /// The offset of the line that holds the copy button under the pointer (a button that is shown only).
    private func copyButtonOffset(at event: NSEvent) -> Int? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let box = fragment.copyRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        return box.offsetBy(dx: frame.minX, dy: frame.minY).contains(p) ? fragment.documentOffset : nil
    }

    /// The fragment of the picture or card under the pointer.
    private func embedFragment(at event: NSEvent) -> PreviewFragment? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let rect = fragment.embedRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        return rect.offsetBy(dx: frame.minX, dy: frame.minY).contains(p) ? fragment : nil
    }

    /// Where the pointer is in the properties, which have all the room their line takes: the property under it (anywhere along its row, and in the
    /// room round the rows, for the nearest; nil beside the box), whether it is on the name, and the web address, if the pointer is on the characters of one. Nil anywhere else.
    private func propertiesHit(at event: NSEvent) -> (row: Int?, inNames: Bool, link: URL?)? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let look = fragment.propertiesLook, let box = fragment.propertiesRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        let inBox = CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY)
        return (look.row(at: inBox), look.isInNames(inBox), look.link(at: inBox))
    }

    /// The cell of a table under the pointer, and the offset of its table's first character.
    private func tableCell(at event: NSEvent) -> (table: Int, cell: TableLook.Cell)? {
        let p = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: p) as? PreviewFragment, let look = fragment.tableLook, let box = fragment.tableRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard let cell = look.cell(at: CGPoint(x: p.x - frame.minX - box.minX, y: p.y - frame.minY - box.minY)) else { return nil }
        // the fragment is the table's row that is under the pointer: the table begins where its first line does
        guard let start = fragment.documentOffset.flatMap(cells.tableStart(containing:)) else { return nil }
        return (start, cell)
    }

    /// Edits `cell` of the table that has the character at `offset` in it or at its end.
    func editCell(_ cell: TableLook.Cell, ofTableContaining offset: Int) {
        guard let start = cells.tableStart(containing: offset) else { return }
        cells.edit(cell, ofTableAt: start, caret: .end)
    }

    /// The file whose picture or card is under the pointer.
    private func embeddedFile(at event: NSEvent) -> URL? { embedFragment(at: event)?.embedLook?.url }

    private func taskLineStart(at event: NSEvent) -> Int? {
        let point = point(for: event)
        guard let fragment = textLayoutManager?.textLayoutFragment(for: point) as? PreviewFragment, let box = fragment.checkboxRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -3, dy: -3).contains(point) else { return nil }
        return fragment.documentOffset
    }
}

extension EditorNSTextView: StyledTextView {
    var styledStorage: NSTextStorage? { textStorage }
    func replaceAllText(with text: String) { string = text }
    func useTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) { typingAttributes = attributes }
    var linkAppearance: [NSAttributedString.Key: Any] { get { linkTextAttributes ?? [:] } set { linkTextAttributes = newValue } }
    /// Draws the fragment again: TextKit 2 draws each in a view of its own under the text view, which the fragment's frame is in.
    func redraw(_ fragment: NSTextLayoutFragment) {
        let frame = fragment.layoutFragmentFrame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        setNeedsDisplay(frame)
        func mark(_ view: NSView) {
            for sub in view.subviews where sub.convert(sub.bounds, to: self).intersects(frame) { sub.needsDisplay = true; mark(sub) }
        }
        mark(self)
    }
}
