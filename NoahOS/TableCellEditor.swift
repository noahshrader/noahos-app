import AppKit

/// The text view that shows over a table's cell, or a property's value, while it is edited. It has an undo history of its own, so that
/// undo there undoes what was typed there; the note's history gets one step for all of it when it is left.
final class InlineEditTextView: NSTextView {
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
/// and wraps as the text does. Tab, Return and the arrow keys go from one cell to the next.
@MainActor final class TableCellEditing: NSObject, NSTextViewDelegate {
    typealias Cell = TableLook.Cell
    /// A cell being edited, and the offset of its table's first character.
    typealias ActiveCell = (table: Int, cell: Cell)
    /// Where the caret goes in a cell that is edited: a point is in window coordinates.
    enum Caret { case start, end, all, point(NSPoint) }

    weak var host: EditorNSTextView?
    /// The tables of the note as it is now; nil while that is not known.
    var tables: () -> [TableBlock]? = { nil }
    /// Makes a change to the note's text, which is an undo step of its own.
    var apply: (TextEdit) -> Void = { _ in }
    /// The cell that is edited changed (nil: none is).
    var activeCellChanged: (ActiveCell?) -> Void = { _ in }
    /// Removes the table that begins at an offset, with its line break.
    var removeTable: (_ start: Int) -> Void = { _ in }
    var typography = Typography() { didSet { styler.typography = typography } }

    /// The text view over the cell being edited, if one is.
    var editingView: NSTextView? { active == nil ? nil : view }

    private(set) var active: ActiveCell?
    /// The text view over the cell being edited (hidden when none is).
    let view: InlineEditTextView
    private let styler = LivePreviewStyler()
    /// The table's text when the cell was entered, to give the note one undo step for what was done in the cell.
    private var original = ""
    private var isLoading = false
    /// The handles of the cell's column and row, and the line that shows where a dragged one goes.
    let columnGrip = TableGrip(axis: .column), rowGrip = TableGrip(axis: .row)
    let dropLine = TableDropLine(frame: .zero)

    override init() {
        view = InlineEditTextView(usingTextLayoutManager: true)
        super.init()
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
        view.onResign = { [weak self] in self?.close() }
        for grip in [columnGrip, rowGrip] {
            grip.onClick = { [weak self, weak grip] in if let grip { self?.showMenu(of: grip) } }
            grip.onDrag = { [weak self, weak grip] point in if let grip { self?.drag(grip, to: point) } }
            grip.onDrop = { [weak self, weak grip] point in if let grip { self?.drop(grip, at: point) } }
        }
    }

    // MARK: Opening and closing

    /// Edits `cell` of the table that begins at offset `start`.
    func edit(_ cell: Cell, ofTableAt start: Int, caret: Caret) {
        guard let host, host.isEditable else { return }
        close()
        guard let block = tables()?.first(where: { $0.range.location == start }),
              cell.row < block.table.rowCount, cell.column < block.table.columnCount else { return }
        if view.superview == nil { for added in [view, columnGrip, rowGrip, dropLine] { host.addSubview(added) } }
        original = (host.string as NSString).substring(with: block.range)
        active = (start, cell)
        activeCellChanged(active)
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

    /// Leaves the cell. What was done in it is one undo step of the note's, unless `undoable` is false (the text is not the
    /// note's any more: it was loaded again).
    func close(giveFocusBack: Bool = false, undoable: Bool = true) {
        guard let host, let current = active else { return }
        active = nil
        view.isHidden = true
        [columnGrip, rowGrip, dropLine].forEach { $0.isHidden = true }
        activeCellChanged(nil)
        if undoable, let block = tables()?.first(where: { $0.range.location == current.table }) {
            let final = (host.string as NSString).substring(with: block.range)
            if final != original {
                // the note's own undo history was left out while the cell was edited: put the table back as it was, then make the change
                let undo = host.undoManager
                undo?.disableUndoRegistration()
                apply(TextEdit(range: block.range, replacement: original, selection: NSRange(location: block.range.location + original.utf16.count, length: 0)))
                undo?.enableUndoRegistration()
                apply(TextEdit(range: NSRange(location: block.range.location, length: original.utf16.count), replacement: final,
                               selection: NSRange(location: block.range.location + final.utf16.count, length: 0)))
            }
        }
        if giveFocusBack { host.window?.makeFirstResponder(host) }
    }

    /// The table, or the cell, is not what it was (the note's text changed): the text view follows the cell, or goes if it is gone.
    func tablesDidChange() {
        guard active != nil, let tables = tables() else { return }
        guard currentBlock(in: tables) != nil else { close(undoable: false); return }
        reposition(ensuringLayout: true)
    }

    private func currentBlock(in tables: [TableBlock]? = nil) -> TableBlock? {
        guard let active, let block = (tables ?? self.tables())?.first(where: { $0.range.location == active.table }),
              active.cell.row < block.table.rowCount, active.cell.column < block.table.columnCount else { return nil }
        return block
    }

    // MARK: Where the text view is

    /// The table's drawing and where its top left is, in the text view's coordinates.
    private func geometry(ensuringLayout: Bool) -> (look: TableLook, origin: CGPoint)? {
        guard let host, let active, let layout = host.textLayoutManager, let content = host.textContentStorage,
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
        guard let active, let (look, top) = geometry(ensuringLayout: ensuringLayout) else { return }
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
        guard !view.hasMarkedText(), let storage = view.textStorage, let active, let block = currentBlock() else { return }
        let selection = view.selectedRange(), alignment = block.table.alignments[active.cell.column], header = active.cell.row == 0
        styler.restyleAll(storage, selection: selection)
        TableLook.finish(storage, header: header, alignment: alignment)
        view.typingAttributes = TableLook.finish(typing: styler.typingAttributes(in: storage, caret: selection.location), header: header, alignment: alignment)
    }

    // MARK: Text view delegate

    func textDidChange(_ notification: Notification) {
        guard !isLoading, let active, let block = currentBlock() else { return }
        restyle()
        let source = MarkdownTable.source(ofCellText: view.string)
        guard block.table.rows[active.cell.row][active.cell.column] != source else { return }
        // written into the note, without an undo step of its own (see `close`)
        let undo = host?.undoManager
        undo?.disableUndoRegistration()
        apply(Formatting.replacing(block, with: block.table.setting(source, row: active.cell.row, column: active.cell.column)))
        undo?.enableUndoRegistration()
        // the note's text changed, so `tablesDidChange` has put the text view where its cell now is
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isLoading else { return }
        restyle()
    }

    /// Tab and Shift-Tab go to the next and the previous cell, Return to the cell below, and Option-Return makes a new line in the
    /// cell; Escape leaves it. Up, Down, Left and Right go to the next cell when the caret is at the edge of this one's text.
    func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let active, let block = currentBlock() else { return false }
        let cell = active.cell, table = block.table, selection = tv.selectedRange()
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            if cell.column + 1 < table.columnCount { go(to: Cell(row: cell.row, column: cell.column + 1), caret: .all) }
            else if cell.row + 1 < table.rowCount { go(to: Cell(row: cell.row + 1, column: 0), caret: .all) }
            else { addRow(then: Cell(row: table.rowCount, column: 0)) }
        case #selector(NSResponder.insertBacktab(_:)):
            if cell.column > 0 { go(to: Cell(row: cell.row, column: cell.column - 1), caret: .all) }
            else if cell.row > 0 { go(to: Cell(row: cell.row - 1, column: table.columnCount - 1), caret: .all) }
        case #selector(NSResponder.insertNewline(_:)):
            if cell.row + 1 < table.rowCount { go(to: Cell(row: cell.row + 1, column: cell.column), caret: .all) }
            else { addRow(then: Cell(row: table.rowCount, column: cell.column)) }
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)):
            tv.insertText("\n", replacementRange: selection)
        case #selector(NSResponder.cancelOperation(_:)):
            close(giveFocusBack: true)
        case #selector(NSResponder.moveUp(_:)):
            guard selection.length == 0, tv.visualLine(of: selection.location).isFirst else { return false }
            if cell.row > 0 { go(to: Cell(row: cell.row - 1, column: cell.column), caret: .end) }
        case #selector(NSResponder.moveDown(_:)):
            guard selection.length == 0, tv.visualLine(of: selection.location).isLast else { return false }
            if cell.row + 1 < table.rowCount { go(to: Cell(row: cell.row + 1, column: cell.column), caret: .end) }
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
            guard selection == NSRange(location: 0, length: 0) else { return false }
            if cell.column > 0 { go(to: Cell(row: cell.row, column: cell.column - 1), caret: .end) }
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)):
            guard selection == NSRange(location: tv.string.utf16.count, length: 0) else { return false }
            if cell.column + 1 < table.columnCount { go(to: Cell(row: cell.row, column: cell.column + 1), caret: .start) }
        default:
            return false
        }
        return true
    }

    private func go(to cell: TableLook.Cell, caret: Caret) {
        guard let active else { return }
        edit(cell, ofTableAt: active.table, caret: caret)
    }

    /// A row after the last one, whose cell `cell` is edited next.
    private func addRow(then cell: TableLook.Cell) {
        guard let start = active?.table else { return }
        close()
        guard let block = tables()?.first(where: { $0.range.location == start }) else { return }
        apply(Formatting.replacing(block, with: block.table.insertingRow(at: block.table.rowCount)))
        edit(cell, ofTableAt: start, caret: .end)
    }

    // MARK: Changing the table

    /// Changes the table, as one undo step, and goes on editing `cell` of it. Nothing is done if `change` gives nil.
    private func change(_ change: (MarkdownTable) -> MarkdownTable?, thenEdit cell: (MarkdownTable) -> TableLook.Cell) {
        guard let start = active?.table else { return }
        close()
        guard let block = tables()?.first(where: { $0.range.location == start }), let table = change(block.table) else { return }
        apply(Formatting.replacing(block, with: table))
        edit(cell(table), ofTableAt: start, caret: .end)
    }

    // MARK: The handles

    /// The menu of the column or row the handle is at.
    func menu(for grip: TableGrip) -> NSMenu? {
        guard let active, let table = currentBlock()?.table else { return nil }
        let (row, column) = (active.cell.row, active.cell.column)
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, enabled: Bool = true, checked: Bool = false, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run(_:)), keyEquivalent: "")
            let target = MenuAction(action)
            item.target = target; item.representedObject = target
            item.isEnabled = enabled; item.state = checked ? .on : .off
            menu.addItem(item)
        }
        switch grip.axis {
        case .column:
            add("Insert Column Left") { self.change({ $0.insertingColumn(at: column) }, thenEdit: { _ in Cell(row: row, column: column) }) }
            add("Insert Column Right") { self.change({ $0.insertingColumn(at: column + 1) }, thenEdit: { _ in Cell(row: row, column: column + 1) }) }
            menu.addItem(.separator())
            for (title, alignment) in [("Align Left", MarkdownTable.Alignment.left), ("Align Center", .center), ("Align Right", .right)] {
                let isOn = table.alignments[column] == alignment
                add(title, checked: isOn) { self.change({ $0.aligning(column: column, to: isOn ? .natural : alignment) }, thenEdit: { _ in Cell(row: row, column: column) }) }
            }
            menu.addItem(.separator())
            add("Move Column Left", enabled: column > 0) { self.change({ $0.movingColumn(from: column, to: column - 1) }, thenEdit: { _ in Cell(row: row, column: column - 1) }) }
            add("Move Column Right", enabled: column + 1 < table.columnCount) { self.change({ $0.movingColumn(from: column, to: column + 1) }, thenEdit: { _ in Cell(row: row, column: column + 1) }) }
            menu.addItem(.separator())
            add("Delete Column", enabled: table.columnCount > 1) { self.change({ $0.deletingColumn(at: column) }, thenEdit: { Cell(row: row, column: min(column, $0.columnCount - 1)) }) }
        case .row:
            // the header stays the first row: nothing goes above it, and it neither moves nor is deleted
            add("Insert Row Above", enabled: row > 0) { self.change({ $0.insertingRow(at: row) }, thenEdit: { _ in Cell(row: row, column: column) }) }
            add("Insert Row Below") { self.change({ $0.insertingRow(at: row + 1) }, thenEdit: { _ in Cell(row: row + 1, column: column) }) }
            menu.addItem(.separator())
            add("Move Row Up", enabled: row > 1) { self.change({ $0.movingRow(from: row, to: row - 1) }, thenEdit: { _ in Cell(row: row - 1, column: column) }) }
            add("Move Row Down", enabled: row > 0 && row + 1 < table.rowCount) { self.change({ $0.movingRow(from: row, to: row + 1) }, thenEdit: { _ in Cell(row: row + 1, column: column) }) }
            menu.addItem(.separator())
            add("Delete Row", enabled: row > 0) { self.change({ $0.deletingRow(at: row) }, thenEdit: { Cell(row: min(row, $0.rowCount - 1), column: column) }) }
        }
        menu.addItem(.separator())
        add("Delete Table") { let start = active.table; self.close(); self.removeTable(start) }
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
        guard let active, let boundary = boundary(for: grip, at: point) else { return }
        let (row, column) = (active.cell.row, active.cell.column)
        switch grip.axis {
        case .column:
            let to = MarkdownTable.destination(movingFrom: column, toBoundary: boundary)
            guard to != column else { return }
            change({ $0.movingColumn(from: column, to: to) }, thenEdit: { _ in Cell(row: row, column: to) })
        case .row:
            let to = MarkdownTable.destination(movingFrom: row, toBoundary: boundary)
            guard row > 0, to != row else { return }
            change({ $0.movingRow(from: row, to: to) }, thenEdit: { _ in Cell(row: to, column: column) })
        }
    }
}

/// A menu item's action, which the item keeps (an item holds its target weakly).
final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run(_ sender: Any?) { action() }
}
