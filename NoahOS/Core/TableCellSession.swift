import Foundation

/// What the view that edits a table's cell in place does for `TableCellSession`: it shows the text view over the cell and hides it again,
/// and says what the note has. The Mac's and the phone's are different views over the same session.
@MainActor protocol TableCellPresenter: AnyObject {
    typealias Cell = MarkdownTable.Cell

    /// The note's text, and its undo history. Nil while the note is not there.
    var noteText: String? { get }
    var noteUndoManager: UndoManager? { get }
    /// Whether the note can be changed.
    var canEdit: Bool { get }
    /// Puts the text view over `cell` of `block`, with the cell's text and the caret in it, and the focus.
    func present(_ cell: Cell, of block: TableBlock, caret: TableCellSession.Caret)
    /// Takes the text view away.
    func dismiss()
    /// The cell was left: the focus goes back to the note if `giveFocusBack`.
    func didClose(giveFocusBack: Bool)
    /// The text view is put where its cell now is.
    func reposition(ensuringLayout: Bool)
}

/// What editing the text of a table's cells in place does to the note, the same on the Mac and the phone: which cell is edited, going on to
/// another (a row is made after the last), changing the table, and one undo step for all that was done in a cell, made when it is left. What is
/// typed in a cell is written into the note's text at once (`write`), without an undo step of its own, since the note's history is left out of
/// the cell's editing: `close` puts the table back as it was when the cell was entered and makes the change in one step.
@MainActor final class TableCellSession {
    typealias Cell = MarkdownTable.Cell
    /// A cell being edited, and the offset of its table's first character.
    typealias ActiveCell = (table: Int, cell: Cell)
    /// Where the caret goes in a cell that is edited: a point is where the cell was clicked, in the coordinates its view reads.
    enum Caret { case start, end, all, point(CGPoint) }

    weak var presenter: TableCellPresenter?
    /// The tables of the note as it is now; nil while that is not known.
    var tables: () -> [TableBlock]? = { nil }
    /// Makes a change to the note's text, which is an undo step of its own.
    var apply: (TextEdit) -> Void = { _ in }
    /// The cell that is edited changed (nil: none is).
    var activeCellChanged: (ActiveCell?) -> Void = { _ in }
    /// Removes the table that begins at an offset, with its line break.
    var removeTable: (_ start: Int) -> Void = { _ in }

    private(set) var active: ActiveCell?
    /// The table's text when the cell was entered, to give the note one undo step for what was done in the cell.
    private var original = ""

    // MARK: Opening and closing

    /// Edits `cell` of the table that begins at offset `start`.
    func edit(_ cell: Cell, ofTableAt start: Int, caret: Caret) {
        guard let presenter, presenter.canEdit else { return }
        close()
        guard let text = presenter.noteText, let block = table(at: start), block.table.contains(cell) else { return }
        original = (text as NSString).substring(with: block.range)
        active = (start, cell)
        activeCellChanged(active)
        presenter.present(cell, of: block, caret: caret)
    }

    /// Leaves the cell. What was done in it is one undo step of the note's, unless `undoable` is false (the text is not the note's any more:
    /// it was loaded again).
    func close(giveFocusBack: Bool = false, undoable: Bool = true) {
        guard let presenter, let current = active else { return }
        active = nil
        presenter.dismiss()
        activeCellChanged(nil)
        if undoable, let text = presenter.noteText, let block = table(at: current.table) {
            let final = (text as NSString).substring(with: block.range)
            if final != original {
                // the note's own undo history was left out while the cell was edited: put the table back as it was, then make the change
                let undo = presenter.noteUndoManager
                undo?.disableUndoRegistration()
                apply(TextEdit(range: block.range, replacement: original, selection: NSRange(location: block.range.location + original.utf16.count, length: 0)))
                undo?.enableUndoRegistration()
                apply(TextEdit(range: NSRange(location: block.range.location, length: original.utf16.count), replacement: final,
                               selection: NSRange(location: block.range.location + final.utf16.count, length: 0)))
            }
        }
        presenter.didClose(giveFocusBack: giveFocusBack)
    }

    /// The table, or the cell, is not what it was (the note's text changed): the text view follows the cell, or goes if it is gone.
    func tablesDidChange() {
        guard active != nil, let tables = tables() else { return }
        guard currentBlock(in: tables) != nil else { close(undoable: false); return }
        presenter?.reposition(ensuringLayout: true)
    }

    /// Where the table that has the character at `offset` in it, or at its end, begins: a table's lines are drawn one at a time, so a point on one
    /// is known by where its line starts.
    func tableStart(containing offset: Int) -> Int? {
        tables()?.first { NSLocationInRange(offset, $0.range) || offset == NSMaxRange($0.range) }?.range.location
    }

    /// The table that begins at offset `start`.
    private func table(at start: Int, in tables: [TableBlock]? = nil) -> TableBlock? {
        (tables ?? self.tables())?.first(where: { $0.range.location == start })
    }

    /// The table of the cell that is edited, if the cell is still in it.
    func currentBlock(in tables: [TableBlock]? = nil) -> TableBlock? {
        guard let active, let block = table(at: active.table, in: tables), block.table.contains(active.cell) else { return nil }
        return block
    }

    // MARK: Writing the cell's text

    /// What is typed in the cell is written into the note's text, without an undo step of its own (see `close`). False if the cell already
    /// has that text.
    @discardableResult
    func write(cellText: String) -> Bool {
        guard let active, let block = currentBlock() else { return false }
        let source = MarkdownTable.source(ofCellText: cellText)
        guard block.table.rows[active.cell.row][active.cell.column] != source else { return false }
        let undo = presenter?.noteUndoManager
        undo?.disableUndoRegistration()
        apply(Formatting.replacing(block, with: block.table.setting(source, row: active.cell.row, column: active.cell.column)))
        undo?.enableUndoRegistration()
        // the note's text changed, so `tablesDidChange` has put the text view where its cell now is
        return true
    }

    // MARK: Going to another cell, and changing the table

    /// Goes to the cell that `move` leads to, with the caret as `caret` says; after the last row, a row is made and its cell is edited, with
    /// the caret at the end.
    func move(_ move: MarkdownTable.Move, caret: Caret) {
        guard let active, let table = currentBlock()?.table else { return }
        switch table.landing(from: active.cell, move) {
        case .cell(let cell)?: edit(cell, ofTableAt: active.table, caret: caret)
        case .newRow(let cell)?: change({ $0.insertingRow(at: $0.rowCount) }, thenEdit: { _ in cell })
        case nil: break
        }
    }

    /// Changes the table, as one undo step, and goes on editing `cell` of it. Nothing is done if `change` gives nil.
    func change(_ change: (MarkdownTable) -> MarkdownTable?, thenEdit cell: (MarkdownTable) -> Cell) {
        guard let start = active?.table else { return }
        close()
        guard let block = table(at: start), let table = change(block.table) else { return }
        apply(Formatting.replacing(block, with: table))
        edit(cell(table), ofTableAt: start, caret: .end)
    }

    /// Leaves the cell and removes the table that begins at offset `start`.
    func deleteTable(at start: Int) {
        close()
        removeTable(start)
    }
}
