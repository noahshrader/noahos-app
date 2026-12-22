import Testing
import Foundation
@testable import NoahOSCore

@Suite struct MarkdownTableReadingTests {
    @Test func cellsAreTheTextBetweenPipes() {
        #expect(MarkdownTable.cells(of: "| a | b c |  d|") == ["a", "b c", "d"])
        #expect(MarkdownTable.cells(of: "a | b") == ["a", "b"])                 // no pipes at the edges
        #expect(MarkdownTable.cells(of: "| a | |") == ["a", ""])               // an empty cell is a cell
    }

    @Test func anEscapedPipeIsTextAndIsPlainInTheCell() {
        #expect(MarkdownTable.cells(of: #"| [[Note\|alias]] | x |"#) == ["[[Note|alias]]", "x"])
        #expect(MarkdownTable.cells(of: #"| a \\| b |"#) == [#"a \\"#, "b"])    // an escaped backslash does not escape the pipe after it
        #expect(MarkdownTable.cells(of: #"| a \| |"#) == ["a |"])               // an escaped pipe at the end is not the closing one
        #expect(MarkdownTable.cells(of: #"| a \* b |"#) == [#"a \* b"#])        // other backslashes stay
    }

    @Test func delimiterRowsGiveAlignments() {
        #expect(MarkdownTable.alignments(ofDelimiter: "| --- | :--- | :-: | ---: |") == [.natural, .left, .center, .right])
        #expect(MarkdownTable.alignments(ofDelimiter: "|-|:-:|") == [.natural, .center])
        #expect(MarkdownTable.alignments(ofDelimiter: "--- | ---") == [.natural, .natural])
        #expect(MarkdownTable.alignments(ofDelimiter: "| a | b |") == nil)
        #expect(MarkdownTable.alignments(ofDelimiter: "| :: | --- |") == nil)
        #expect(MarkdownTable.alignments(ofDelimiter: "---") == nil)           // a rule, not a delimiter
    }

    @Test func aTableNeedsAHeaderAndADelimiterOfTheSameWidth() {
        #expect(MarkdownTable.parse(["| a | b |", "| - | - |"])?.rows == [["a", "b"]])
        #expect(MarkdownTable.parse(["| a | b |", "| - |"]) == nil)
        #expect(MarkdownTable.parse(["| a | b |"]) == nil)
        #expect(MarkdownTable.parse(["just text", "| - |"]) == nil)
    }

    @Test func shortRowsAreMadeUpAndLongRowsCut() {
        let t = MarkdownTable.parse(["| a | b |", "| - | - |", "| 1 |", "| 1 | 2 | 3 |"])!
        #expect(t.rows == [["a", "b"], ["1", ""], ["1", "2"]])
    }

    @Test func obsidianStyleTablesAreRead() {
        let t = MarkdownTable.parse(["| Focus | Area                      | Notes |", "| ----- | ------------------------- | ----- |",
                                      "| 1     | ==**[[Mental Power]]**==  | I’ve been running on stress |"])!
        #expect(t.rows[1] == ["1", "==**[[Mental Power]]**==", "I’ve been running on stress"])
    }
}

@Suite struct MarkdownTableWritingTests {
    @Test func columnsAreMadeToLineUp() {
        let t = MarkdownTable(rows: [["Focus", "Notes"], ["1", "short"], ["22", "a longer one"]], alignments: [.natural, .natural])
        #expect(t.formatted() == """
        | Focus | Notes        |
        | ----- | ------------ |
        | 1     | short        |
        | 22    | a longer one |
        """)
    }

    @Test func alignmentsAreInTheDelimiterAndInThePadding() {
        let t = MarkdownTable(rows: [["a", "b", "c", "d"], ["1", "2", "3", "4"]], alignments: [.natural, .left, .center, .right])
        #expect(t.formatted() == """
        | a   | b   |  c  |   d |
        | --- | :-- | :-: | --: |
        | 1   | 2   |  3  |   4 |
        """)
    }

    @Test func pipesAreEscapedAndWritingThenReadingGivesTheSameTable() {
        let t = MarkdownTable(rows: [["a|b", "[[Note|alias]]"], ["x", ""]], alignments: [.right, .center])
        let written = t.formatted()
        #expect(written.contains(#"a\|b"#) && written.contains(#"[[Note\|alias]]"#))
        #expect(MarkdownTable.parse(written.components(separatedBy: "\n")) == t)
    }

    @Test func wideCharactersCountTwo() {
        let t = MarkdownTable(rows: [["名前", "b"], ["x", "y"]], alignments: [.natural, .natural])
        #expect(t.formatted().components(separatedBy: "\n")[2] == "| x    | y   |")
    }

    @Test func aBlankTableHasEmptyCells() {
        let t = MarkdownTable.blank(rows: 2, columns: 2)
        #expect(t.rows == [["", ""], ["", ""]] && t.formatted() == "|     |     |\n| --- | --- |\n|     |     |")
    }
}

@Suite struct MarkdownTableChangeTests {
    let table = MarkdownTable(rows: [["a", "b", "c"], ["1", "2", "3"], ["4", "5", "6"]], alignments: [.left, .center, .right])

    @Test func settingACell() {
        #expect(table.setting("x", row: 1, column: 2).rows[1] == ["1", "2", "x"])
        #expect(table.setting("x", row: 9, column: 0) == table)
    }

    @Test func rowsAreAddedRemovedAndMoved() {
        #expect(table.insertingRow(at: 2).rows == [["a", "b", "c"], ["1", "2", "3"], ["", "", ""], ["4", "5", "6"]])
        #expect(table.insertingRow(at: 99).rowCount == 4)
        #expect(table.deletingRow(at: 1)?.rows == [["a", "b", "c"], ["4", "5", "6"]])
        #expect(MarkdownTable.blank(rows: 1, columns: 2).deletingRow(at: 0) == nil)
        #expect(table.movingRow(from: 2, to: 1).rows == [["a", "b", "c"], ["4", "5", "6"], ["1", "2", "3"]])
        #expect(table.movingRow(from: 1, to: 2).rows == [["a", "b", "c"], ["4", "5", "6"], ["1", "2", "3"]])
        #expect(table.movingRow(from: 0, to: 2).rows[2] == ["a", "b", "c"])    // the header is a row like another: whichever is first is the header
    }

    @Test func columnsKeepTheirAlignmentWhenTheyMove() {
        let moved = table.movingColumn(from: 0, to: 2)
        #expect(moved.rows == [["b", "c", "a"], ["2", "3", "1"], ["5", "6", "4"]])
        #expect(moved.alignments == [.center, .right, .left])
        let added = table.insertingColumn(at: 1)
        #expect(added.rows[1] == ["1", "", "2", "3"] && added.alignments == [.left, .natural, .center, .right])
        #expect(table.deletingColumn(at: 1)?.rows[0] == ["a", "c"])
        #expect(MarkdownTable.blank(rows: 2, columns: 1).deletingColumn(at: 0) == nil)
    }

    @Test func aColumnIsAligned() {
        #expect(table.aligning(column: 0, to: .center).alignments == [.center, .center, .right])
    }
}

@Suite struct TableBlockTests {
    let note = "Intro\n\n| A | B |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n\n## Next\n| x | y |\n"

    @Test func aTableIsFoundAndItsLinesAreTableLines() {
        let model = LivePreviewModel.parse(note)
        #expect(model.tables.count == 1 && model.tables[0].lines == 2...5)
        #expect(model.lines.map(\.kind) == [.paragraph, .paragraph, .table, .table, .table, .table, .paragraph, .heading(2), .paragraph, .paragraph])
        #expect(model.tables[0].table.rows == [["A", "B"], ["1", "2"], ["3", "4"]])
        #expect(slice(note, model.tables[0].range) == "| A | B |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |")
        #expect(model.objectLines == [2, 3, 4, 5])
    }

    @Test func aHeadingOrABlankLineEndsATable() {
        let model = LivePreviewModel.parse("| a |\n| - |\n| 1 |\n## H\n| 2 |\n")
        #expect(model.tables.first?.lines == 0...2)
    }

    @Test func aHeaderWithNoRowsIsATable() {
        #expect(LivePreviewModel.parse("| a | b |\n| - | - |").tables.first?.table.rowCount == 1)
    }

    @Test func notInCodeOrFrontmatterOrWhenTheDelimiterDoesNotMatch() {
        #expect(LivePreviewModel.parse("```\n| a |\n| - |\n```\n").tables.isEmpty)
        #expect(LivePreviewModel.parse("---\n| a |\n| - |\n---\n").tables.isEmpty)
        #expect(LivePreviewModel.parse("| a | b |\n| - |\n").tables.isEmpty)
        #expect(LivePreviewModel.parse("a | b\nplain\n").tables.isEmpty)
    }

    @Test func tablesWithoutLeadingPipesAreTables() {
        #expect(LivePreviewModel.parse("a | b\n--|--\n1 | 2\n").tables.first?.table.rows == [["a", "b"], ["1", "2"]])
    }

    private func slice(_ text: String, _ r: NSRange) -> String { (text as NSString).substring(with: r) }
}

@Suite struct TableObjectTests {
    // lines: 0 Intro, 1 blank, 2..5 table, 6 blank, 7 After
    let text = "Intro\n\n| A | B |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n\nAfter"
    var model: LivePreviewModel { LivePreviewModel.parse(text) }
    var tableEnd: Int { model.tables[0].range.location + model.tables[0].range.length }

    @Test func theCaretRestsAtTheEndOfTheTableWhereverItLands() {
        let m = model
        #expect(m.restingCaret(m.lines[3].range.location + 2, from: 0) == tableEnd)
        #expect(m.restingCaret(m.lines[2].range.location, from: 0) == tableEnd)
        // a step left from the end leaves it, to the end of the line above
        #expect(m.restingCaret(tableEnd - 1, from: tableEnd) == m.tables[0].range.location - 1)
    }

    @Test func backspaceOnATableTakesAllItsLinesAndOneBreak() {
        let m = model
        let edit = m.backspace(at: tableEnd, in: text)!
        #expect(edit.applied(to: text) == "Intro\n\n\nAfter")
        #expect(m.deleteForward(at: m.lines[3].range.location, in: text)?.applied(to: text) == "Intro\n\n\nAfter")
    }

    @Test func aTableAtTheEndGoesWithTheBreakBeforeIt() {
        let t = "Intro\n| A |\n| - |\n| 1 |"
        let m = LivePreviewModel.parse(t)
        #expect(m.backspace(at: (t as NSString).length, in: t)?.applied(to: t) == "Intro")
    }

    @Test func aLineWithTextBelowATableSelectsItInsteadOfJoiningIt() {
        let t = "| A |\n| - |\nAfter"   // the line below has no pipe: not a row
        let m = LivePreviewModel.parse(t)
        let edit = m.backspace(at: (t as NSString).range(of: "After").location, in: t)!
        #expect(edit.replacement.isEmpty && edit.range.length == 0 && edit.selection.location == m.tables[0].range.location + m.tables[0].range.length)
    }

    @Test func nothingIsTypedInATableButALineBreakAtItsEndGoesOn() {
        let m = model
        #expect(m.blocksEdit(in: NSRange(location: m.lines[3].range.location + 2, length: 0), replacement: "x"))
        #expect(!m.blocksEdit(in: NSRange(location: tableEnd, length: 0), replacement: "\n"))
        #expect(m.blocksEdit(in: NSRange(location: tableEnd, length: 0), replacement: "x"))
        #expect(!m.blocksEdit(in: NSRange(location: 2, length: 0), replacement: "x"))
    }

    @Test func somethingPutInATableGoesAfterIt() {
        let m = model
        #expect(m.placeOutsideObject(m.lines[4].range.location + 1) == tableEnd)
        #expect(m.placeOutsideObject(2) == 2)
    }
}

@Suite struct TableEditTests {
    @Test func aTableIsMadeOnTheLineAfterTheOneWithTheCaret() {
        let edit = Formatting.insertingTable(rows: 2, columns: 2, in: "Intro\nNext", at: 2)
        let made = edit.applied(to: "Intro\nNext")
        #expect(made == "Intro\n\n|     |     |\n| --- | --- |\n|     |     |\n\nNext")
        #expect(LivePreviewModel.parse(made).tables.count == 1)
        #expect(edit.selection.location == (made as NSString).range(of: "|\n\nNext").location + 1)
    }

    @Test func aTableAtTheEndOfTheNote() {
        let made = Formatting.insertingTable(rows: 2, columns: 2, in: "Intro", at: 5).applied(to: "Intro")
        #expect(made == "Intro\n\n|     |     |\n| --- | --- |\n|     |     |")
    }

    @Test func aBlankLineIsWhereTheTableGoes() {
        let text = "Intro\n\nNext"
        let edit = Formatting.insertingTable(rows: 2, columns: 2, in: text, at: 6)
        let made = edit.applied(to: text)
        #expect(made == "Intro\n\n|     |     |\n| --- | --- |\n|     |     |\n\nNext")
        #expect(LivePreviewModel.parse(made).tables.count == 1)
    }

    @Test func anEmptyNoteGetsOne() {
        let made = Formatting.insertingTable(rows: 2, columns: 2, in: "", at: 0).applied(to: "")
        #expect(made.hasPrefix("|     |") && LivePreviewModel.parse(made).tables.count == 1)
    }

    @Test func aTableIsWrittenAgainInPlace() {
        let text = "Intro\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\nAfter"
        let block = LivePreviewModel.parse(text).tables[0]
        let edit = Formatting.replacing(block, with: block.table.setting("longer", row: 1, column: 0))
        #expect(edit.applied(to: text) == "Intro\n\n| A      | B   |\n| ------ | --- |\n| longer | 2   |\n\nAfter")
    }
}

@Suite struct MarkdownTableCellTextTests {
    @Test func aBreakIsALineBreak() {
        #expect(MarkdownTable.text(ofCell: "one<br>two<BR/>three<br />four") == "one\ntwo\nthree\nfour")
    }

    @Test func aLineBreakIsABreak() {
        #expect(MarkdownTable.source(ofCellText: "one\ntwo\r\nthree") == "one<br>two<br>three")
    }

    @Test func aCellComesBackAsItWas() {
        let source = "one<br>two"
        #expect(MarkdownTable.source(ofCellText: MarkdownTable.text(ofCell: source)) == source)
    }
}

@Suite struct MarkdownTableDropTests {
    @Test func droppedBelowItself() {
        #expect(MarkdownTable.destination(movingFrom: 1, toBoundary: 4) == 3)   // after the 3rd, which has moved up by one
    }

    @Test func droppedAboveItself() {
        #expect(MarkdownTable.destination(movingFrom: 3, toBoundary: 1) == 1)
    }

    @Test func droppedWhereItWasChangesNothing() {
        let t = MarkdownTable.blank(rows: 4, columns: 2).setting("x", row: 2, column: 0)
        for boundary in [2, 3] {
            let to = MarkdownTable.destination(movingFrom: 2, toBoundary: boundary)
            #expect(t.movingRow(from: 2, to: to) == t)
        }
    }
}

@Suite struct TableLayoutTests {
    private func widths(_ natural: [CGFloat], minimum: CGFloat = 40, in total: CGFloat) -> [CGFloat] {
        TableLayout.columnWidths(wanting: natural, minimum: minimum, in: total)
    }

    @Test func columnsThatFitFillTheText() {
        let w = widths([100, 100, 200], in: 800)
        #expect(w.reduce(0, +) == 800)
        #expect(w[2] > w[0] && w[0] == w[1])
    }

    @Test func narrowColumnsKeepWhatTheyWantAndWideOnesShareTheRest() {
        let w = widths([60, 500, 500], in: 560)
        #expect(w[0] == 60 && abs(w[1] - 250) <= 1 && abs(w[2] - 250) <= 1)
        #expect(w.reduce(0, +) == 560)
    }

    @Test func noColumnIsNarrowerThanTheMinimum() {
        let w = widths([5, 5, 900], minimum: 40, in: 300)
        #expect(w.allSatisfy { $0 >= 40 })
    }

    @Test func aTextTooNarrowForTheMinimumsShareItEqually() {
        #expect(widths([100, 100, 100], minimum: 50, in: 90) == [30, 30, 30])
    }

    @Test func aColumnWithNothingInItStillGetsRoom() {
        #expect(widths([0, 0], minimum: 40, in: 300) == [150, 150])
    }
}

@Suite struct MarkdownTableMoveTests {
    typealias Cell = MarkdownTable.Cell
    private let table = MarkdownTable.blank(rows: 3, columns: 2)

    private func landing(_ row: Int, _ column: Int, _ move: MarkdownTable.Move) -> MarkdownTable.Landing? {
        table.landing(from: Cell(row: row, column: column), move)
    }

    @Test func tabGoesInReadingOrderAndAfterTheLastCellToANewRow() {
        #expect(landing(0, 0, .next) == .cell(Cell(row: 0, column: 1)))
        #expect(landing(0, 1, .next) == .cell(Cell(row: 1, column: 0)))      // the end of a row goes on to the next
        #expect(landing(2, 1, .next) == .newRow(Cell(row: 3, column: 0)))
    }

    @Test func shiftTabGoesBackAndStopsAtTheFirstCell() {
        #expect(landing(1, 1, .previous) == .cell(Cell(row: 1, column: 0)))
        #expect(landing(1, 0, .previous) == .cell(Cell(row: 0, column: 1)))
        #expect(landing(0, 0, .previous) == nil)
    }

    @Test func returnGoesDownAndFromTheLastRowToANewOneInTheSameColumn() {
        #expect(landing(0, 1, .below) == .cell(Cell(row: 1, column: 1)))
        #expect(landing(2, 1, .below) == .newRow(Cell(row: 3, column: 1)))
    }

    @Test func theArrowsGoToTheNeighbourAndStopAtTheEdge() {
        #expect(landing(1, 0, .up) == .cell(Cell(row: 0, column: 0)))
        #expect(landing(1, 0, .down) == .cell(Cell(row: 2, column: 0)))
        #expect(landing(1, 1, .left) == .cell(Cell(row: 1, column: 0)))
        #expect(landing(1, 0, .right) == .cell(Cell(row: 1, column: 1)))
        #expect(landing(0, 0, .up) == nil && landing(2, 0, .down) == nil)       // no row is made
        #expect(landing(1, 0, .left) == nil && landing(1, 1, .right) == nil)
    }

    @Test func aCellIsInTheTableIfItsRowAndColumnAre() {
        #expect(table.contains(Cell(row: 2, column: 1)))
        #expect(!table.contains(Cell(row: 3, column: 0)) && !table.contains(Cell(row: 0, column: 2)))
    }
}
