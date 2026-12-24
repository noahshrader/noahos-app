import AppKit

/// The text view that shows over a table's cell, or a property's value, while it is edited. It has an undo history of its own, so that
/// undo there undoes what was typed there; the note's history gets one step for all of it when it is left.
final class InlineEditTextView: MarkdownSourceTextView {
    var onResign: (() -> Void)?
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onResign?()
        return true
    }

    func forgetHistory() { history.removeAllActions() }
}

/// Editing the text of a table's cells in place. A cell is edited in a text view laid over it (`InlineEditTextView`), styled as the cell is
/// drawn; whatever is typed there is written into the note's text at once, so the table, which is drawn from that text, grows
/// and wraps as the text does. Tab, Return and the arrow keys go from one cell to the next. Which cell is edited, going to another, changing
/// the table and the note's undo step are `TableCellSession`'s, the same on the phone (`PhoneTableCellEditing`); this is the text view and
/// where it is.
@MainActor final class TableCellEditing: NSObject, NSTextViewDelegate, TableCellPresenter {
    typealias Cell = TableCellSession.Cell
    typealias ActiveCell = TableCellSession.ActiveCell
    typealias Caret = TableCellSession.Caret

    weak var host: EditorNSTextView?
    private let session = TableCellSession()
    /// The tables of the note as it is now; nil while that is not known.
    var tables: () -> [TableBlock]? { get { session.tables } set { session.tables = newValue } }
    /// Makes a change to the note's text, which is an undo step of its own.
    var apply: (TextEdit) -> Void { get { session.apply } set { session.apply = newValue } }
    /// The cell that is edited changed (nil: none is).
    var activeCellChanged: (ActiveCell?) -> Void { get { session.activeCellChanged } set { session.activeCellChanged = newValue } }
    /// Removes the table that begins at an offset, with its line break.
    var removeTable: (_ start: Int) -> Void { get { session.removeTable } set { session.removeTable = newValue } }
    var typography = Typography() { didSet { styler.typography = typography } }

    /// The text view over the cell being edited, if one is.
    var editingView: NSTextView? { active == nil ? nil : view }

    var active: ActiveCell? { session.active }
    /// The text view over the cell being edited (hidden when none is).
    let view: InlineEditTextView
    private let styler = LivePreviewStyler()
    private var isLoading = false
    /// The handles of the cell's column and row, and the line that shows where a dragged one goes.
    let columnGrip = TableGrip(axis: .column), rowGrip = TableGrip(axis: .row)
    let dropLine = TableDropLine(frame: .zero)

    override init() {
        view = InlineEditTextView(usingTextLayoutManager: true)
        super.init()
        session.presenter = self
        styler.isCell = true
        view.delegate = self
        view.configureForMarkdown()
        view.textContainer?.lineFragmentPadding = 0   // the cell's padding is its inset, as it is where the table is drawn
        view.drawsBackground = false
        view.linkTextAttributes = [:]   // the text has its own look for links, the same as is drawn when it is not edited
        view.isHidden = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setAccessibilityLabel("Table cell")
        view.onResign = { [weak self] in self?.session.close() }
        for grip in [columnGrip, rowGrip] {
            grip.onClick = { [weak self, weak grip] in if let grip { self?.showMenu(of: grip) } }
            grip.onDrag = { [weak self, weak grip] point in if let grip { self?.drag(grip, to: point) } }
            grip.onDrop = { [weak self, weak grip] point in if let grip { self?.drop(grip, at: point) } }
        }
    }

    // MARK: Opening and closing

    /// Edits `cell` of the table that begins at offset `start`.
    func edit(_ cell: Cell, ofTableAt start: Int, caret: Caret) { session.edit(cell, ofTableAt: start, caret: caret) }

    /// Where the table that has the character at `offset` in it, or at its end, begins.
    func tableStart(containing offset: Int) -> Int? { session.tableStart(containing: offset) }

    /// Leaves the cell. What was done in it is one undo step of the note's, unless `undoable` is false (the text is not the
    /// note's any more: it was loaded again).
    func close(giveFocusBack: Bool = false, undoable: Bool = true) { session.close(giveFocusBack: giveFocusBack, undoable: undoable) }

    /// The table, or the cell, is not what it was (the note's text changed): the text view follows the cell, or goes if it is gone.
    func tablesDidChange() { session.tablesDidChange() }

    var noteText: String? { host?.string }
    var noteUndoManager: UndoManager? { host?.undoManager }
    var canEdit: Bool { host?.isEditable == true }

    func present(_ cell: Cell, of block: TableBlock, caret: Caret) {
        guard let host else { return }
        if view.superview == nil { for added in [view, columnGrip, rowGrip, dropLine] { host.addSubview(added) } }
        host.setSelectedRange(NSRange(location: NSMaxRange(block.range), length: 0))   // the note's selection is in the table
        isLoading = true
        view.string = MarkdownTable.text(ofCell: block.table.rows[cell.row][cell.column])
        view.forgetHistory()
        isLoading = false
        view.isHidden = false
        columnGrip.isHidden = false
        rowGrip.isHidden = false
        rowGrip.isDraggable = cell.row > 0
        reposition(ensuringLayout: true)
        host.window?.makeFirstResponder(view)
        switch caret {
        case .start: view.setSelectedRange(NSRange(location: 0, length: 0))
        case .end: view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        case .all: view.selectAll(nil)
        case .point(let point):
            let index = view.characterIndexForInsertion(at: view.convert(point, from: nil))
            view.setSelectedRange(NSRange(location: min(index, view.string.utf16.count), length: 0))
        }
        restyle()
    }

    func dismiss() {
        view.isHidden = true
        [columnGrip, rowGrip, dropLine].forEach { $0.isHidden = true }
    }

    func didClose(giveFocusBack: Bool) {
        if giveFocusBack { host?.window?.makeFirstResponder(host) }
    }

    // MARK: Where the text view is

    /// The table's drawing and where its top left is, in the text view's coordinates.
    private func geometry(ensuringLayout: Bool) -> (look: TableLook, origin: CGPoint)? {
        guard let host, let active = session.active, let layout = host.textLayoutManager, let content = host.textContentStorage,
              let location = content.location(content.documentRange.location, offsetBy: active.table) else { return nil }
        var found: PreviewFragment?
        layout.enumerateTextLayoutFragments(from: location, options: ensuringLayout ? [.ensuresLayout] : []) { fragment in
            found = fragment as? PreviewFragment
            return false
        }
        guard let fragment = found, let look = fragment.tableLook, let box = fragment.tableRect,
              active.cell.row < look.rowHeights.count, active.cell.column < look.columnWidths.count else { return nil }
        let origin = host.textContainerOrigin, frame = fragment.layoutFragmentFrame
        return (look, CGPoint(x: origin.x + frame.minX + box.minX, y: origin.y + frame.minY + box.minY))
    }

    /// Puts the text view over its cell, and the handles at its column and row.
    func reposition(ensuringLayout: Bool = false) {
        guard let active = session.active, let (look, top) = geometry(ensuringLayout: ensuringLayout) else { return }
        let rect = look.rect(of: active.cell).offsetBy(dx: top.x, dy: top.y)
        let padX = typography.tableCellPaddingX, padY = typography.tableCellPaddingY
        if view.frame != rect { view.frame = rect }
        view.textContainerInset = NSSize(width: padX, height: padY)
        view.textContainer?.size = NSSize(width: rect.width - 2 * padX, height: CGFloat.greatestFiniteMagnitude)
        // the handles sit on the table's top edge and left edge
        let column = look.rect(of: Cell(row: 0, column: active.cell.column)), row = look.rect(of: Cell(row: active.cell.row, column: 0))
        columnGrip.frame.origin = NSPoint(x: top.x + column.midX - columnGrip.frame.width / 2, y: top.y - columnGrip.frame.height / 2)
        rowGrip.frame.origin = NSPoint(x: top.x - rowGrip.frame.width / 2, y: top.y + row.midY - rowGrip.frame.height / 2)
    }

    // MARK: Styling the text

    private func restyle() {
        guard !view.hasMarkedText(), let storage = view.textStorage, let active = session.active, let block = session.currentBlock() else { return }
        view.typingAttributes = TableLook.restyle(storage, with: styler, selection: view.selectedRange(), header: active.cell.row == 0,
                                                  alignment: block.table.alignments[active.cell.column])
    }

    // MARK: Text view delegate

    func textDidChange(_ notification: Notification) {
        guard !isLoading, session.currentBlock() != nil else { return }
        restyle()
        session.write(cellText: view.string)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isLoading else { return }
        restyle()
    }

    /// Tab and Shift-Tab go to the next and the previous cell, Return to the cell below, and Option-Return makes a new line in the
    /// cell; Escape leaves it. Up, Down, Left and Right go to the next cell when the caret is at the edge of this one's text.
    func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard session.currentBlock() != nil else { return false }
        let selection = tv.selectedRange()
        switch selector {
        case #selector(NSResponder.insertTab(_:)): session.move(.next, caret: .all)
        case #selector(NSResponder.insertBacktab(_:)): session.move(.previous, caret: .all)
        case #selector(NSResponder.insertNewline(_:)): session.move(.below, caret: .all)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)):
            tv.insertText("\n", replacementRange: selection)
        case #selector(NSResponder.cancelOperation(_:)):
            close(giveFocusBack: true)
        case #selector(NSResponder.moveUp(_:)):
            guard selection.length == 0, tv.visualLine(of: selection.location).isFirst else { return false }
            session.move(.up, caret: .end)
        case #selector(NSResponder.moveDown(_:)):
            guard selection.length == 0, tv.visualLine(of: selection.location).isLast else { return false }
            session.move(.down, caret: .end)
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
            guard selection == NSRange(location: 0, length: 0) else { return false }
            session.move(.left, caret: .end)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)):
            guard selection == NSRange(location: tv.string.utf16.count, length: 0) else { return false }
            session.move(.right, caret: .start)
        default:
            return false
        }
        return true
    }

    // MARK: The handles

    /// The menu of the column or row the handle is at.
    func menu(for grip: TableGrip) -> NSMenu? {
        guard let active = session.active, let table = session.currentBlock()?.table else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, checked: Bool = false, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run(_:)), keyEquivalent: "")
            let target = MenuAction(action)
            item.target = target; item.representedObject = target
            item.isEnabled = enabled; item.state = checked ? .on : .off
            menu.addItem(item)
        }
        let groups = grip.axis == .column ? TableCommands.column(of: active.cell, in: table) : TableCommands.row(of: active.cell, in: table)
        for (index, group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for command in group { add(command.title, enabled: command.isEnabled, checked: command.isChecked) { self.session.change(command.change, thenEdit: command.thenEdit) } }
        }
        menu.addItem(.separator())
        add("Delete Table") { self.session.deleteTable(at: active.table) }
        return menu
    }

    private func showMenu(of grip: TableGrip) {
        guard let menu = menu(for: grip) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: grip.bounds.maxY + 2), in: grip)
    }

    /// The line before which a dragged handle's row or column goes if let go at `point` (a boundary: see `TableLook`).
    private func boundary(for grip: TableGrip, at point: NSPoint) -> Int? {
        guard let (look, top) = geometry(ensuringLayout: false) else { return nil }
        return grip.axis == .column ? look.columnBoundary(near: point.x - top.x) : look.rowBoundary(near: point.y - top.y)
    }

    private func drag(_ grip: TableGrip, to point: NSPoint) {
        guard let boundary = boundary(for: grip, at: point), let (look, top) = geometry(ensuringLayout: false) else { return }
        let width: CGFloat = 3
        dropLine.frame = grip.axis == .column
            ? NSRect(x: top.x + look.columnBoundaryX(boundary) - width / 2, y: top.y, width: width, height: look.size.height)
            : NSRect(x: top.x, y: top.y + look.rowBoundaryY(boundary) - width / 2, width: look.size.width, height: width)
        dropLine.isHidden = false
    }

    /// A handle was let go: its row or column is moved to where the line was.
    private func drop(_ grip: TableGrip, at point: NSPoint) {
        dropLine.isHidden = true
        guard let active = session.active, let boundary = boundary(for: grip, at: point) else { return }
        let (row, column) = (active.cell.row, active.cell.column)
        switch grip.axis {
        case .column:
            let to = MarkdownTable.destination(movingFrom: column, toBoundary: boundary)
            guard to != column else { return }
            session.change({ $0.movingColumn(from: column, to: to) }, thenEdit: { _ in Cell(row: row, column: to) })
        case .row:
            let to = MarkdownTable.destination(movingFrom: row, toBoundary: boundary)
            guard row > 0, to != row else { return }
            session.change({ $0.movingRow(from: row, to: to) }, thenEdit: { _ in Cell(row: to, column: column) })
        }
    }
}

/// A menu item's action, which the item keeps (an item holds its target weakly).
final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run(_ sender: Any?) { action() }
}
