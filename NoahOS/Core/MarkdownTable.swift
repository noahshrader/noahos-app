import Foundation

/// A GitHub-flavoured Markdown table, which is what Obsidian reads and writes: a header row, a delimiter row (`| --- | :-: |`)
/// that gives each column's alignment, and body rows. Cells hold Markdown (`**bold**`, `[[links]]`); a pipe inside one is
/// written `\|` in the file and is a plain `|` here (so `[[Note|alias]]` is what a cell holds).
nonisolated struct MarkdownTable: Equatable, Sendable {
    enum Alignment: Equatable, Sendable { case natural, left, center, right }

    /// The rows, the header first. Every row has `columnCount` cells.
    private(set) var rows: [[String]]
    private(set) var alignments: [Alignment]

    var columnCount: Int { alignments.count }
    var rowCount: Int { rows.count }

    init(rows: [[String]], alignments: [Alignment]) {
        let width = max(alignments.count, 1)
        self.alignments = alignments.isEmpty ? [.natural] : alignments
        self.rows = (rows.isEmpty ? [[]] : rows).map { Array(($0 + Array(repeating: "", count: width)).prefix(width)) }
    }

    /// A table of empty cells: one header row and `rows - 1` below it.
    static func blank(rows: Int, columns: Int) -> MarkdownTable {
        MarkdownTable(rows: Array(repeating: Array(repeating: "", count: columns), count: max(rows, 1)), alignments: Array(repeating: .natural, count: max(columns, 1)))
    }

    // MARK: Cells

    /// A cell's place: its row (the header is row 0) and its column.
    struct Cell: Equatable, Sendable { var row: Int, column: Int }

    /// What a key does to go from a cell to another. Tab goes to the next cell in reading order (`next`) and Shift-Tab to the previous one,
    /// Return to the cell below (`below`); both make a row when there is none after the last. The arrows go to the neighbour and stop at the
    /// table's edge.
    enum Move: Sendable { case next, previous, below, up, down, left, right }

    /// Where a move ends: in a cell, or in the first cell that goes in a row to be made after the last.
    enum Landing: Equatable, Sendable { case cell(Cell), newRow(Cell) }

    func contains(_ cell: Cell) -> Bool { cell.row < rowCount && cell.column < columnCount }

    /// Where `move` goes from `cell`. Nil if it goes nowhere.
    func landing(from cell: Cell, _ move: Move) -> Landing? {
        let (row, column) = (cell.row, cell.column)
        switch move {
        case .next:
            if column + 1 < columnCount { return .cell(Cell(row: row, column: column + 1)) }
            return row + 1 < rowCount ? .cell(Cell(row: row + 1, column: 0)) : .newRow(Cell(row: rowCount, column: 0))
        case .previous:
            if column > 0 { return .cell(Cell(row: row, column: column - 1)) }
            return row > 0 ? .cell(Cell(row: row - 1, column: columnCount - 1)) : nil
        case .below:
            return row + 1 < rowCount ? .cell(Cell(row: row + 1, column: column)) : .newRow(Cell(row: rowCount, column: column))
        case .up: return row > 0 ? .cell(Cell(row: row - 1, column: column)) : nil
        case .down: return row + 1 < rowCount ? .cell(Cell(row: row + 1, column: column)) : nil
        case .left: return column > 0 ? .cell(Cell(row: row, column: column - 1)) : nil
        case .right: return column + 1 < columnCount ? .cell(Cell(row: row, column: column + 1)) : nil
        }
    }

    // MARK: Reading

    /// The cells of one line of a table: the text between unescaped pipes, trimmed, without the pipes at the edges.
    static func cells(of line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in line {
            if escaped { current.append(ch == "|" ? "|" : "\\\(ch)"); escaped = false }   // `\|` is a pipe; any other backslash stays
            else if ch == "\\" { escaped = true }
            else if ch == "|" { cells.append(current); current = "" }
            else { current.append(ch) }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        var trimmed = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("|"), !trimmed.isEmpty { trimmed.removeFirst() }
        if hasClosingPipe(line), !trimmed.isEmpty { trimmed.removeLast() }
        return trimmed
    }

    /// Whether the line ends with a pipe that closes a cell (an escaped one is text).
    private static func hasClosingPipe(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasSuffix("|") else { return false }
        var backslashes = 0
        for ch in t.dropLast().reversed() { if ch == "\\" { backslashes += 1 } else { break } }
        return backslashes % 2 == 0
    }

    /// Whether the line has a pipe that separates cells.
    static func hasPipe(_ line: String) -> Bool {
        var escaped = false
        for ch in line {
            if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "|" { return true }
        }
        return false
    }

    /// The alignments a delimiter row (`| --- | :-: | --: |`) gives, or nil if the line is not one.
    static func alignments(ofDelimiter line: String) -> [Alignment]? {
        guard hasPipe(line) else { return nil }
        let parts = cells(of: line)
        guard !parts.isEmpty else { return nil }
        var result: [Alignment] = []
        for part in parts {
            let left = part.hasPrefix(":"), right = part.hasSuffix(":")
            let dashes = part.dropFirst(left ? 1 : 0).dropLast(right && part.count > (left ? 1 : 0) ? 1 : 0)
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            result.append(left && right ? .center : left ? .left : right ? .right : .natural)
        }
        return result
    }

    /// The table that `lines` hold: a header row, a delimiter row with as many cells, and the rows after. Nil if they are not one.
    /// A row with too few cells is made up with empty ones, one with too many loses the rest.
    static func parse(_ lines: [String]) -> MarkdownTable? {
        guard lines.count >= 2, hasPipe(lines[0]), let alignments = alignments(ofDelimiter: lines[1]) else { return nil }
        let header = cells(of: lines[0])
        guard header.count == alignments.count else { return nil }
        return MarkdownTable(rows: [header] + lines.dropFirst(2).map(cells(of:)), alignments: alignments)
    }

    // MARK: A cell's text

    private static let lineBreak = try! NSRegularExpression(pattern: "<br\\s*/?>", options: .caseInsensitive)

    /// What a cell's source shows: a `<br>` is a line break, the only way a cell has more than one line.
    static func text(ofCell source: String) -> String {
        lineBreak.stringByReplacingMatches(in: source, range: NSRange(location: 0, length: (source as NSString).length), withTemplate: "\n")
    }

    /// The source of a cell that shows `text`: its line breaks are `<br>`.
    static func source(ofCellText text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "<br>")
    }

    // MARK: Writing

    /// The table as Markdown, its columns padded to line up (as Obsidian writes it), without a line break at the end.
    func formatted() -> String {
        let written = rows.map { $0.map(Self.escaped) }
        let widths = (0..<columnCount).map { c in max(3, written.map { Self.displayWidth($0[c]) }.max() ?? 3) }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { c, text in Self.padded(text, to: widths[c], alignment: alignments[c]) }.joined(separator: " | ") + " |"
        }
        let delimiter = "| " + (0..<columnCount).map { c -> String in
            let w = widths[c]
            switch alignments[c] {
            case .natural: return String(repeating: "-", count: w)
            case .left: return ":" + String(repeating: "-", count: w - 1)
            case .right: return String(repeating: "-", count: w - 1) + ":"
            case .center: return ":" + String(repeating: "-", count: w - 2) + ":"
            }
        }.joined(separator: " | ") + " |"
        var out = [line(written[0]), delimiter]
        out += written.dropFirst().map(line)
        return out.joined(separator: "\n")
    }

    private static func escaped(_ cell: String) -> String {
        cell.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "\\|")
    }

    private static func padded(_ text: String, to width: Int, alignment: Alignment) -> String {
        let room = max(width - displayWidth(text), 0)
        switch alignment {
        case .natural, .left: return text + String(repeating: " ", count: room)
        case .right: return String(repeating: " ", count: room) + text
        case .center: return String(repeating: " ", count: room / 2) + text + String(repeating: " ", count: room - room / 2)
        }
    }

    /// The columns a text takes up when written: wide characters (CJK, emoji) count two.
    static func displayWidth(_ text: String) -> Int {
        text.reduce(0) { total, ch in
            guard let scalar = ch.unicodeScalars.first else { return total }
            let v = scalar.value
            let wide = (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v)
                || (0xFE30...0xFE6F).contains(v) || (0xFF00...0xFF60).contains(v) || (0xFFE0...0xFFE6).contains(v)
                || (0x1F300...0x1FAFF).contains(v) || (0x20000...0x3FFFD).contains(v)
            return total + (wide ? 2 : 1)
        }
    }

    // MARK: Changing

    func setting(_ text: String, row: Int, column: Int) -> MarkdownTable {
        guard rows.indices.contains(row), alignments.indices.contains(column) else { return self }
        var t = self
        t.rows[row][column] = text
        return t
    }

    /// An empty row at `index` (`rowCount` is after the last).
    func insertingRow(at index: Int) -> MarkdownTable {
        var t = self
        t.rows.insert(Array(repeating: "", count: columnCount), at: min(max(index, 0), rowCount))
        return t
    }

    /// Where a row or column that is `from` ends up (an index into the others) when it is dropped on the line before `boundary`,
    /// the lines between rows (or columns) being counted from 0, the one above the first.
    static func destination(movingFrom from: Int, toBoundary boundary: Int) -> Int { boundary > from ? boundary - 1 : boundary }

    /// Without row `index`. Nil if that is the only row, which would leave no table.
    func deletingRow(at index: Int) -> MarkdownTable? {
        guard rows.indices.contains(index), rowCount > 1 else { return nil }
        var t = self
        t.rows.remove(at: index)
        return t
    }

    /// Row `from` taken out and put back so that it is at `to` (an index into the rows as they are after it is taken out).
    func movingRow(from: Int, to: Int) -> MarkdownTable {
        guard rows.indices.contains(from) else { return self }
        var t = self
        let row = t.rows.remove(at: from)
        t.rows.insert(row, at: min(max(to, 0), t.rowCount))
        return t
    }

    func insertingColumn(at index: Int) -> MarkdownTable {
        var t = self
        let at = min(max(index, 0), columnCount)
        t.alignments.insert(.natural, at: at)
        for r in t.rows.indices { t.rows[r].insert("", at: at) }
        return t
    }

    /// Without column `index`. Nil if that is the only column.
    func deletingColumn(at index: Int) -> MarkdownTable? {
        guard alignments.indices.contains(index), columnCount > 1 else { return nil }
        var t = self
        t.alignments.remove(at: index)
        for r in t.rows.indices { t.rows[r].remove(at: index) }
        return t
    }

    func movingColumn(from: Int, to: Int) -> MarkdownTable {
        guard alignments.indices.contains(from) else { return self }
        var t = self
        let alignment = t.alignments.remove(at: from)
        let at = min(max(to, 0), t.columnCount)
        t.alignments.insert(alignment, at: at)
        for r in t.rows.indices {
            let cell = t.rows[r].remove(at: from)
            t.rows[r].insert(cell, at: at)
        }
        return t
    }

    func aligning(column: Int, to alignment: Alignment) -> MarkdownTable {
        guard alignments.indices.contains(column) else { return self }
        var t = self
        t.alignments[column] = alignment
        return t
    }
}
