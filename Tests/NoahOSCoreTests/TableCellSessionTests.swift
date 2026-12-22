import Testing
import Foundation
@testable import NoahOSCore

/// Editing a table's cells in place, on an invented note, with a presenter that only keeps count of what it was asked to do.
@MainActor @Suite struct TableCellSessionTests {
    typealias Cell = MarkdownTable.Cell
    private let start = "Intro\n\n".utf16.count
    private let text = "Intro\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\nEnd\n"

    @MainActor private final class Note: TableCellPresenter {
        var text: String
        var canEdit = true
        let undo = UndoManager()
        var presented: [(cell: Cell, caret: String)] = []
        var dismissed = 0, closes: [Bool] = [], repositioned = 0
        /// The edits that were made while the note's history was taking them in: the undo steps there are.
        var undoSteps = 0
        var changes: [String] = []
        let session = TableCellSession()

        init(_ text: String) {
            self.text = text
            session.presenter = self
            session.tables = { [unowned self] in LivePreviewModel.parse(self.text).tables }
            session.apply = { [unowned self] edit in
                self.text = edit.applied(to: self.text)
                if self.undo.isUndoRegistrationEnabled { self.undoSteps += 1 }
            }
            session.activeCellChanged = { [unowned self] active in self.changes.append(active.map { "\($0.cell.row),\($0.cell.column)" } ?? "none") }
        }

        var noteText: String? { text }
        var noteUndoManager: UndoManager? { undo }
        func present(_ cell: Cell, of block: TableBlock, caret: TableCellSession.Caret) { presented.append((cell, "\(caret)")) }
        func dismiss() { dismissed += 1 }
        func didClose(giveFocusBack: Bool) { closes.append(giveFocusBack) }
        func reposition(ensuringLayout: Bool) { repositioned += 1 }

        var table: MarkdownTable? { LivePreviewModel.parse(text).tables.first?.table }
    }

    @Test func aCellIsOpenedWithTheCaretAsAskedAndTheActiveCellIsToldOf() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .all)
        #expect(note.session.active?.cell == Cell(row: 1, column: 1) && note.session.active?.table == start)
        #expect(note.presented.map(\.cell) == [Cell(row: 1, column: 1)] && note.presented.map(\.caret) == ["all"])
        #expect(note.changes == ["1,1"])
    }

    @Test func nothingIsOpenedInANoteThatCannotBeChangedOrForACellThatIsNotThere() {
        let note = Note(text)
        note.canEdit = false
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.canEdit = true
        note.session.edit(Cell(row: 3, column: 0), ofTableAt: start, caret: .end)
        note.session.edit(Cell(row: 1, column: 0), ofTableAt: start + 1, caret: .end)
        #expect(note.session.active == nil && note.presented.isEmpty && note.changes.isEmpty)
    }

    @Test func openingAnotherCellLeavesTheFirstOne() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .end)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        #expect(note.dismissed == 1 && note.changes == ["1,0", "none", "1,1"])
    }

    @Test func whatIsTypedInACellIsInTheNoteAtOnceAndIsOneUndoStepWhenTheCellIsLeft() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        #expect(note.session.write(cellText: "two"))
        #expect(note.session.write(cellText: "two and more"))
        #expect(!note.session.write(cellText: "two and more"))                    // nothing changed
        #expect(note.table?.rows[1][1] == "two and more")
        #expect(note.undoSteps == 0)
        let typed = note.text
        note.session.close(giveFocusBack: true)
        #expect(note.text == typed && note.undoSteps == 1 && note.closes == [true] && note.session.active == nil)
        #expect(note.changes.last == "none")
    }

    @Test func aCellThatWasNotChangedMakesNoUndoStep() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.session.close()
        #expect(note.undoSteps == 0 && note.text == text)
    }

    @Test func aCellLeftBecauseTheTextWasLoadedAgainMakesNoUndoStep() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.session.write(cellText: "two")
        note.session.close(undoable: false)
        #expect(note.undoSteps == 0 && note.session.active == nil && note.dismissed == 1)
    }

    @Test func tabGoesOnAndMakesARowAfterTheLastCell() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .end)
        note.session.move(.next, caret: .all)
        #expect(note.session.active?.cell == Cell(row: 1, column: 1) && note.presented.last?.caret == "all")
        note.session.move(.next, caret: .all)
        #expect(note.table?.rowCount == 3 && note.session.active?.cell == Cell(row: 2, column: 0))
        #expect(note.presented.last?.caret == "end")                                // a new row is entered at the end of its cell
        #expect(note.undoSteps == 1)
    }

    @Test func returnFromTheLastRowMakesARowAndStaysInTheColumn() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.session.move(.below, caret: .all)
        #expect(note.table?.rowCount == 3 && note.session.active?.cell == Cell(row: 2, column: 1))
    }

    @Test func anArrowAtTheTablesEdgeGoesNowhereAndMakesNoRow() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.session.move(.down, caret: .end)
        note.session.move(.right, caret: .start)
        #expect(note.table?.rowCount == 2 && note.session.active?.cell == Cell(row: 1, column: 1) && note.presented.count == 1)
        note.session.move(.up, caret: .end)
        #expect(note.session.active?.cell == Cell(row: 0, column: 1) && note.presented.last?.caret == "end")
    }

    @Test func aChangeToTheTableIsOneUndoStepAndEditsTheCellItSays() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .end)
        note.session.write(cellText: "one")
        note.session.change({ $0.insertingColumn(at: 1) }, thenEdit: { _ in Cell(row: 1, column: 1) })
        #expect(note.table?.columnCount == 3 && note.table?.rows[1] == ["one", "", "2"])
        #expect(note.session.active?.cell == Cell(row: 1, column: 1))
        #expect(note.undoSteps == 2)                                                // what was typed, and the change
    }

    @Test func aChangeThatGivesNothingLeavesTheCellAndDoesNothingMore() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .end)
        note.session.change({ _ in nil }, thenEdit: { _ in Cell(row: 0, column: 0) })
        #expect(note.session.active == nil && note.text == text)
    }

    @Test func theTextViewFollowsItsCellWhenTheTableChangesAndGoesWhenTheTableIsGone() {
        let note = Note(text)
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.session.tablesDidChange()
        #expect(note.repositioned == 1 && note.session.active != nil)
        note.text = "Intro\n"
        note.session.tablesDidChange()
        #expect(note.session.active == nil && note.dismissed == 1 && note.undoSteps == 0)
    }

    @Test func deletingTheTableLeavesTheCellFirst() {
        let note = Note(text)
        var removed: [Int] = []
        note.session.removeTable = { removed.append($0) }
        note.session.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end)
        note.session.deleteTable(at: start)
        #expect(removed == [start] && note.session.active == nil)
    }
}
