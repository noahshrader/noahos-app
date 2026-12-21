import UIKit

/// The text view that shows over a table's cell while it is edited. It has an undo history of its own, so that undo there undoes what was typed
/// there; the note's history gets one step for all of it when the cell is left. Tab and Shift-Tab (a keyboard) go to the next and the previous cell,
/// Escape leaves it.
final class InlineEditUITextView: UITextView, EditableText {
    var onResign: (() -> Void)?
    var onTab: ((_ forward: Bool) -> Void)?
    var onEscape: (() -> Void)?
    /// (Lazy: `UITextView(usingTextLayoutManager:)` does not run this class's own initializers.)
    private lazy var history = UndoManager()
    override var undoManager: UndoManager? { history }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onResign?()
        return true
    }

    func forgetHistory() { history.removeAllActions() }

    override var keyCommands: [UIKeyCommand]? {
        let next = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tabForward))
        let previous = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(tabBackward))
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escaped))
        for command in [next, previous, escape] { command.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + [next, previous, escape]
    }

    @objc private func tabForward() { onTab?(true) }
    @objc private func tabBackward() { onTab?(false) }
    @objc private func escaped() { onEscape?() }

    var isComposing: Bool { markedTextRange != nil }
    var content: String { text }
    var selection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }
    func apply(_ edit: TextEdit, selection: NSRange?) { applyEdit(edit, selection: selection) }
}

/// Editing the text of a table's cells in place, as the Mac does (`TableCellEditing` there). A cell is edited in a text view laid over it
/// (`InlineEditUITextView`), styled as the cell is drawn; whatever is typed there is written into the note's text at once, so the table, which is
/// drawn from that text, grows and wraps as the text does. Tapping a cell edits it; Return goes to the next cell (a new row after the last), and
/// the table button of the bar above the keyboard has what can be done with the cell's row and column while one is edited.
@MainActor final class TableCellEditing: NSObject, UITextViewDelegate {
    typealias Cell = TableLook.Cell
    /// A cell being edited, and the offset of its table's first character.
    typealias ActiveCell = (table: Int, cell: Cell)
    /// Where the caret goes in a cell that is edited: a point is in the note text view's coordinates.
    enum Caret { case end, all, point(CGPoint) }

    weak var host: NoteUITextView?
    /// The tables of the note as it is now; nil while that is not known.
    var tables: () -> [TableBlock]? = { nil }
    /// Makes a change to the note's text.
    var apply: (TextEdit) -> Void = { _ in }
    /// The cell that is edited changed (nil: none is).
    var activeCellChanged: (ActiveCell?) -> Void = { _ in }
    /// Removes the table that begins at an offset, with its line break.
    var removeTable: (_ start: Int) -> Void = { _ in }
    var typography = Typography() { didSet { styler.typography = typography } }

    /// The text view over the cell being edited, if one is.
    var editingView: InlineEditUITextView? { active == nil ? nil : view }

    private(set) var active: ActiveCell?
    /// The text view over the cell being edited (hidden when none is).
    private let view: InlineEditUITextView
    private let styler = LivePreviewStyler()
    /// The table's text when the cell was entered, to give the note one undo step for what was done in the cell.
    private var original = ""
    private var isLoading = false

    override init() {
        view = InlineEditUITextView(usingTextLayoutManager: true)
        super.init()
        styler.isCell = true
        view.delegate = self
        view.configureMarkdownTyping()
        view.returnKeyType = .next
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainer.lineFragmentPadding = 0      // the cell's padding is its inset, as it is where the table is drawn
        view.linkTextAttributes = [:]                  // the text has its own look for links, the same as is drawn when it is not edited
        view.isHidden = true
        view.accessibilityLabel = "Table cell"
        view.onResign = { [weak self] in self?.close() }
        view.onTab = { [weak self] forward in self?.tab(forward: forward) }
        view.onEscape = { [weak self] in self?.close(giveFocusBack: true) }
    }

    // MARK: Opening and closing

    /// Edits `cell` of the table that begins at offset `start`.
    func edit(_ cell: Cell, ofTableAt start: Int, caret: Caret) {
        guard let host, host.isEditable else { return }
        close()
        guard let block = tables()?.first(where: { $0.range.location == start }),
              cell.row < block.table.rowCount, cell.column < block.table.columnCount else { return }
        if view.superview == nil { host.addSubview(view) }
        original = (host.text as NSString).substring(with: block.range)
        active = (start, cell)
        activeCellChanged(active)
        host.selectedRange = NSRange(location: NSMaxRange(block.range), length: 0)      // the note's selection is in the table
        isLoading = true
        view.text = MarkdownTable.text(ofCell: block.table.rows[cell.row][cell.column])
        view.forgetHistory()
        isLoading = false
        view.isHidden = false
        view.inputAccessoryView = host.formatBar      // the bar goes with the keyboard to the cell
        reposition(ensuringLayout: true)
        _ = view.becomeFirstResponder()
        switch caret {
        case .end: view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
        case .all: view.selectAll(nil)
        case .point(let point):
            let position = view.closestPosition(to: view.convert(point, from: host)) ?? view.endOfDocument
            view.selectedTextRange = view.textRange(from: position, to: position)
        }
        restyle()
        scrollToCaret()
    }

    /// Leaves the cell. What was done in it is one undo step of the note's, unless `undoable` is false (the text is not the note's any more: it
    /// was loaded again).
    func close(giveFocusBack: Bool = false, undoable: Bool = true) {
        guard let host, let current = active else { return }
        active = nil
        view.isHidden = true
        activeCellChanged(nil)
        if undoable, let block = tables()?.first(where: { $0.range.location == current.table }) {
            let final = (host.text as NSString).substring(with: block.range)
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
        host.inputAccessoryView = host.formatBar
        if giveFocusBack { _ = host.becomeFirstResponder() } else if view.isFirstResponder { _ = view.resignFirstResponder() }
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
        guard let host, let active, let layout = host.textLayoutManager, let content = layout.textContentManager as? NSTextContentStorage,
              let location = content.location(content.documentRange.location, offsetBy: active.table) else { return nil }
        var found: PreviewFragment?
        layout.enumerateTextLayoutFragments(from: location, options: ensuringLayout ? [.ensuresLayout] : []) { fragment in
            found = fragment as? PreviewFragment
            return false
        }
        guard let fragment = found, let look = fragment.tableLook, let box = fragment.tableRect,
              active.cell.row < look.rowHeights.count, active.cell.column < look.columnWidths.count else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (look, CGPoint(x: host.textContainerInset.left + frame.minX + box.minX, y: host.textContainerInset.top + frame.minY + box.minY))
    }

    /// Puts the text view over its cell.
    func reposition(ensuringLayout: Bool = false) {
        guard let active, let (look, top) = geometry(ensuringLayout: ensuringLayout) else { return }
        let rect = look.rect(of: active.cell).offsetBy(dx: top.x, dy: top.y)
        if view.frame != rect { view.frame = rect }
        view.textContainerInset = UIEdgeInsets(top: typography.tableCellPaddingY, left: typography.tableCellPaddingX,
                                               bottom: typography.tableCellPaddingY, right: typography.tableCellPaddingX)
    }

    /// The caret is brought into view when it moves, or the cell grows.
    private func scrollToCaret() {
        guard let host, let caret = view.selectedTextRange?.end else { return }
        host.scrollRectToVisible(view.convert(view.caretRect(for: caret), to: host).insetBy(dx: 0, dy: -12), animated: false)
    }

    // MARK: Styling the text

    private func restyle() {
        guard !view.isComposing, let active, let block = currentBlock() else { return }
        let selection = view.selectedRange, alignment = block.table.alignments[active.cell.column], header = active.cell.row == 0
        styler.restyleAll(view.textStorage, selection: selection)
        TableLook.finish(view.textStorage, header: header, alignment: alignment)
        view.typingAttributes = TableLook.finish(typing: styler.typingAttributes(in: view.textStorage, caret: selection.location), header: header, alignment: alignment)
    }

    // MARK: Text view delegate

    func textViewDidChange(_ textView: UITextView) {
        guard !isLoading, let active, let block = currentBlock() else { return }
        restyle()
        let source = MarkdownTable.source(ofCellText: view.text)
        guard block.table.rows[active.cell.row][active.cell.column] != source else { return }
        // written into the note, without an undo step of its own (see `close`)
        let undo = host?.undoManager
        undo?.disableUndoRegistration()
        apply(Formatting.replacing(block, with: block.table.setting(source, row: active.cell.row, column: active.cell.column)))
        undo?.enableUndoRegistration()
        // the note's text changed, so `tablesDidChange` has put the text view where its cell now is
        scrollToCaret()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isLoading else { return }
        restyle()
    }

    /// Return goes to the next cell, and makes a row after the last; a line break is only ever pasted in.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
        guard replacement == "\n" else { return true }
        tab(forward: true)
        return false
    }

    /// The next cell, in reading order (a new row after the last), or the previous one.
    private func tab(forward: Bool) {
        guard let active, let table = currentBlock()?.table else { return }
        let cell = active.cell
        if forward {
            if cell.column + 1 < table.columnCount { go(to: Cell(row: cell.row, column: cell.column + 1), caret: .all) }
            else if cell.row + 1 < table.rowCount { go(to: Cell(row: cell.row + 1, column: 0), caret: .all) }
            else { addRow(then: Cell(row: table.rowCount, column: 0)) }
        } else if cell.column > 0 {
            go(to: Cell(row: cell.row, column: cell.column - 1), caret: .all)
        } else if cell.row > 0 {
            go(to: Cell(row: cell.row - 1, column: table.columnCount - 1), caret: .all)
        }
    }

    private func go(to cell: Cell, caret: Caret) {
        guard let active else { return }
        edit(cell, ofTableAt: active.table, caret: caret)
    }

    /// A row after the last one, whose cell `cell` is edited next.
    private func addRow(then cell: Cell) {
        guard let start = active?.table else { return }
        close()
        guard let block = tables()?.first(where: { $0.range.location == start }) else { return }
        apply(Formatting.replacing(block, with: block.table.insertingRow(at: block.table.rowCount)))
        edit(cell, ofTableAt: start, caret: .end)
    }

    // MARK: Changing the table

    /// Changes the table, as one undo step, and goes on editing `cell` of it. Nothing is done if `change` gives nil.
    private func change(_ change: (MarkdownTable) -> MarkdownTable?, thenEdit cell: (MarkdownTable) -> Cell) {
        guard let start = active?.table else { return }
        close()
        guard let block = tables()?.first(where: { $0.range.location == start }), let table = change(block.table) else { return }
        apply(Formatting.replacing(block, with: table))
        edit(cell(table), ofTableAt: start, caret: .end)
    }

    /// What the table button offers while a cell is edited: its row, its column, and the table (`TableCommands`).
    func menuElements() -> [UIMenuElement] {
        guard let active, let table = currentBlock()?.table else { return [] }
        func submenu(_ title: String, _ symbol: String, _ groups: [[TableCommand]]) -> UIMenu {
            let sections = groups.map { group in
                UIMenu(options: .displayInline, children: group.map { command in
                    UIAction(title: command.title, attributes: command.isEnabled ? [] : .disabled, state: command.isChecked ? .on : .off) { [weak self] _ in
                        self?.change(command.change, thenEdit: command.thenEdit)
                    }
                })
            }
            return UIMenu(title: title, image: UIImage(systemName: symbol), children: sections)
        }
        let delete = UIAction(title: "Delete Table", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            let start = active.table
            self?.close()
            self?.removeTable(start)
        }
        return [submenu("Row", "rectangle.split.1x2", TableCommands.row(of: active.cell, in: table)),
                submenu("Column", "rectangle.split.2x1", TableCommands.column(of: active.cell, in: table)),
                UIMenu(options: .displayInline, children: [delete])]
    }
}
