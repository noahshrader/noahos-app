import Foundation

/// One thing that can be done to a table from the cell being edited: what a column's or a row's menu offers (the Mac's handles, the phone's
/// table button). `change` makes the new table (nil if it cannot be made), and `thenEdit` says which cell is edited after it.
struct TableCommand {
    let title: String
    var isEnabled = true
    var isChecked = false
    let change: (MarkdownTable) -> MarkdownTable?
    let thenEdit: (MarkdownTable) -> TableLook.Cell
}

enum TableCommands {
    typealias Cell = TableLook.Cell

    /// What can be done to the column of `cell`, in groups (a menu puts a line between them): insert, align, move, delete.
    static func column(of cell: Cell, in table: MarkdownTable) -> [[TableCommand]] {
        let (row, column) = (cell.row, cell.column)
        func same(_ column: Int) -> (MarkdownTable) -> Cell { { _ in Cell(row: row, column: column) } }
        let alignments: [(String, MarkdownTable.Alignment)] = [("Align Left", .left), ("Align Center", .center), ("Align Right", .right)]
        return [
            [TableCommand(title: "Insert Column Left", change: { $0.insertingColumn(at: column) }, thenEdit: same(column)),
             TableCommand(title: "Insert Column Right", change: { $0.insertingColumn(at: column + 1) }, thenEdit: same(column + 1))],
            alignments.map { title, alignment in
                let isOn = table.alignments[column] == alignment      // chosen again, it is taken back
                return TableCommand(title: title, isChecked: isOn, change: { $0.aligning(column: column, to: isOn ? .natural : alignment) }, thenEdit: same(column))
            },
            [TableCommand(title: "Move Column Left", isEnabled: column > 0, change: { $0.movingColumn(from: column, to: column - 1) }, thenEdit: same(column - 1)),
             TableCommand(title: "Move Column Right", isEnabled: column + 1 < table.columnCount, change: { $0.movingColumn(from: column, to: column + 1) }, thenEdit: same(column + 1))],
            [TableCommand(title: "Delete Column", isEnabled: table.columnCount > 1, change: { $0.deletingColumn(at: column) },
                          thenEdit: { Cell(row: row, column: min(column, $0.columnCount - 1)) })],
        ]
    }

    /// What can be done to the row of `cell`. The header stays the first row: nothing goes above it, and it neither moves nor is deleted.
    static func row(of cell: Cell, in table: MarkdownTable) -> [[TableCommand]] {
        let (row, column) = (cell.row, cell.column)
        func same(_ row: Int) -> (MarkdownTable) -> Cell { { _ in Cell(row: row, column: column) } }
        return [
            [TableCommand(title: "Insert Row Above", isEnabled: row > 0, change: { $0.insertingRow(at: row) }, thenEdit: same(row)),
             TableCommand(title: "Insert Row Below", change: { $0.insertingRow(at: row + 1) }, thenEdit: same(row + 1))],
            [TableCommand(title: "Move Row Up", isEnabled: row > 1, change: { $0.movingRow(from: row, to: row - 1) }, thenEdit: same(row - 1)),
             TableCommand(title: "Move Row Down", isEnabled: row > 0 && row + 1 < table.rowCount, change: { $0.movingRow(from: row, to: row + 1) }, thenEdit: same(row + 1))],
            [TableCommand(title: "Delete Row", isEnabled: row > 0, change: { $0.deletingRow(at: row) }, thenEdit: { Cell(row: min(row, $0.rowCount - 1), column: column) })],
        ]
    }
}
