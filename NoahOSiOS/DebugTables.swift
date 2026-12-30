#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devTables` (with `-devWorkspace` on a disposable workspace holding `Notes/T.md`, a heading, a table of two columns and three rows
/// (`| Name | Qty |`), and a last line, and `-devFolder Notes -devNote Notes/T.md`) drives the note's real text view through a table's cells: a tap on a
/// cell is for the cell, the text view over it is where the cell is and as high as its row, what is typed there is written into the note at once, Return goes
/// on (and makes a row at the end), what was done in a cell is one undo step, the table button has the row's and the column's menu while a cell is edited,
/// and a table can be deleted (`-devHold` waits a while with a cell open, to look at it). Prints PASS/FAIL lines to stderr and exits. It overwrites that note.
enum TableScenario {
    @MainActor static func run(workspaceRoot: URL) async {
        let s = Scenario()
        let file = workspaceRoot.appendingPathComponent("Notes/T.md")
        func disk() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        guard let tv = await EditScenario.find(s, where: { $0.contains("| Name") }), s.checkNow("the note opened as editable text", tv.isEditable) else { s.finish() }
        let original = tv.text ?? ""
        func tick() async { try? await Task.sleep(for: .milliseconds(400)) }
        await tick()
        let cells = tv.cells
        typealias Cell = TableLook.Cell
        func block() -> TableBlock? { cells.tables()?.first }
        func cell(_ r: Int, _ c: Int) -> String? { block().map { $0.table.rows[r][c] } }
        func fragment() -> PreviewFragment? {
            guard let block = block(), let layout = tv.textLayoutManager, let content = layout.textContentManager as? NSTextContentStorage,
                  let location = content.location(content.documentRange.location, offsetBy: block.range.location) else { return nil }
            var found: PreviewFragment?
            layout.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { found = $0 as? PreviewFragment; return false }
            return found
        }
        func type(_ string: String) {
            guard let view = cells.editingView else { return }
            if view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: string) ?? true { view.insertText(string) }
        }
        /// What a tap in the cell is for, from where the cell is drawn.
        func tapPoint(_ cell: Cell) -> CGPoint? {
            guard let f = fragment(), let look = f.tableLook, let box = f.tableRect else { return nil }
            let rect = look.rect(of: cell), frame = f.layoutFragmentFrame
            return CGPoint(x: tv.textContainerInset.left + frame.minX + box.minX + rect.midX, y: tv.textContainerInset.top + frame.minY + box.minY + rect.midY)
        }
        func action(titled title: String, in elements: [UIMenuElement]) -> UIAction? {
            for element in elements {
                if let a = element as? UIAction, a.title == title { return a }
                if let menu = element as? UIMenu, let found = action(titled: title, in: menu.children) { return found }
            }
            return nil
        }

        guard let first = block() else { s.check("the table was found", false); s.finish() }
        s.check("the table has 2 columns and 3 rows, as written (\(first.table.columnCount) × \(first.table.rowCount))", first.table.columnCount == 2 && first.table.rowCount == 3)
        s.check("the table button makes a table while no cell is edited", tv.formatBar.tableMenu == nil)

        // a tap on a cell is for the cell, and opens it where it is
        guard let point = tapPoint(Cell(row: 1, column: 1)), let target = tv.targetAt?(point), case .tableCell(_, let tapped, _) = target else {
            s.check("a tap on a cell is for the cell", false); s.finish()
        }
        s.check("a tap on a cell is for that cell", tapped == Cell(row: 1, column: 1))
        tv.onTap?(target)
        await tick()
        s.check("the cell is edited in a text view over it", cells.active?.cell == Cell(row: 1, column: 1) && cells.editingView?.isHidden == false && cells.editingView?.isFirstResponder == true)
        s.check("it shows the cell's text", cells.editingView?.text == MarkdownTable.text(ofCell: cell(1, 1) ?? "?"))
        if let f = fragment(), let look = f.tableLook, let view = cells.editingView {
            s.check("it is as high as the row (\(view.frame.height) / \(look.rowHeights[1])) and as wide as the column", abs(view.frame.height - look.rowHeights[1]) < 0.5 && abs(view.frame.width - look.columnWidths[1]) < 0.5)
            s.check("it is where the cell is drawn", view.frame.contains(point))
        } else { s.check("the table is drawn", false) }
        s.check("a tap in the cell being edited is the cell's own", tv.targetAt?(point) == nil)
        s.check("the table button has the table's menu now", tv.formatBar.tableMenu != nil && !(tv.formatBar.tableMenu?().isEmpty ?? true))
        let before = cell(1, 1) ?? ""
        if ProcessInfo.processInfo.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(14)) }      // to look at the cell being edited

        // typing is written into the note at once
        type(" plus")
        await tick()
        s.check("what is typed is in the note's text at once (\(cell(1, 1) ?? "nil"))", cell(1, 1) == before + " plus" && tv.text.contains(" plus"))
        s.check("…and is saved", await s.wait(8) { disk() == tv.text })
        type("**b**")
        await tick()
        s.check("Markdown typed in a cell stays Markdown in the note", cell(1, 1)?.hasSuffix("**b**") == true)

        // Return goes to the next cell, and the last makes a row
        type("\n")
        await tick()
        s.check("Return goes to the next cell in the row's order", cells.active?.cell == Cell(row: 2, column: 0))
        type("\n")
        await tick()
        s.check("…and on to the next", cells.active?.cell == Cell(row: 2, column: 1))
        type("\n")
        await tick()
        s.check("Return in the last cell makes a row and edits its first cell", block()?.table.rowCount == 4 && cells.active?.cell == Cell(row: 3, column: 0))
        type("new")
        await tick()
        s.check("a cell of the new row takes text", cell(3, 0) == "new")

        // what was done in the cells is one undo step
        cells.close()
        await tick()
        s.check("leaving the cell shows the bar's table button as the button that makes a table", tv.formatBar.tableMenu == nil)
        s.check("the table is not in the note's text twice", tv.text.components(separatedBy: "| Name").count == 2)
        tv.undoManager?.undo()
        await tick()
        s.check("one undo takes away all that was typed in the new row's cell", block()?.table.rowCount == 4 && cell(3, 0) == "")
        tv.undoManager?.undo()
        await tick()
        s.check("the next takes the row away", block()?.table.rowCount == 3 && cell(1, 1)?.hasSuffix("**b**") == true)
        tv.undoManager?.undo()
        await tick()
        s.check("the next takes away all that was typed in the first cell, and the note is as it was", tv.text == original)
        for _ in 1...3 { tv.undoManager?.redo(); await tick() }
        s.check("redo brings it all back", cell(3, 0) == "new" && cell(1, 1)?.hasSuffix("**b**") == true)

        // the table button's menu: a row below, a column to the right, alignment
        guard let start = block()?.range.location else { s.check("the table is there", false); s.finish() }
        cells.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .end)
        await tick()
        let rows = block()?.table.rowCount ?? 0
        if let insert = action(titled: "Insert Row Below", in: cells.menuElements()) {
            insert.performWithSender(nil, target: nil)
            await tick()
            s.check("Insert Row Below makes a row under the cell and edits the cell there", block()?.table.rowCount == rows + 1 && cells.active?.cell == Cell(row: 2, column: 0))
        } else { s.check("the menu has Insert Row Below", false) }
        if let insert = action(titled: "Insert Column Right", in: cells.menuElements()) {
            insert.performWithSender(nil, target: nil)
            await tick()
            s.check("Insert Column Right makes a column and edits the cell in it", block()?.table.columnCount == 3 && cells.active?.cell == Cell(row: 2, column: 1))
        } else { s.check("the menu has Insert Column Right", false) }
        if let align = action(titled: "Align Center", in: cells.menuElements()) {
            align.performWithSender(nil, target: nil)
            await tick()
            s.check("Align Center aligns the column", block()?.table.alignments[1] == .center)
        } else { s.check("the menu has Align Center", false) }
        s.check("the header's row cannot be moved up or deleted: a cell of the header has them off", {
            cells.edit(Cell(row: 0, column: 0), ofTableAt: start, caret: .end)
            return action(titled: "Delete Row", in: cells.menuElements())?.attributes.contains(.disabled) == true
        }())
        await tick()

        // deleting the table
        if let delete = action(titled: "Delete Table", in: cells.menuElements()) {
            delete.performWithSender(nil, target: nil)
            await tick()
            s.check("Delete Table takes the table out of the note", !tv.text.contains("| Name") && cells.active == nil && tv.text.contains("Last line"))
        } else { s.check("the menu has Delete Table", false) }
        s.check("…and the change is saved", await s.wait(8) { disk() == tv.text })
        s.finish()
    }
}

/// Debug builds only. `-devTableScroll` (with `-devWorkspace` on a disposable workspace holding `Notes/Long.md`, a heading and a table of 80 rows with a line
/// after it, and `-devFolder Notes -devNote Notes/Long.md`) scrolls the note's real text view down the table and back, as a finger does (a step a
/// frame, from the display link), and times the frames: what the person feels as friction is a frame that takes the main thread longer than the
/// screen's refresh. Prints the figures and PASS/FAIL lines to stderr and exits.
enum TableScrollScenario {
    @MainActor static func run() async {
        let s = Scenario()
        guard let tv = await EditScenario.find(s, where: { $0.contains("| Row 79") }), s.checkNow("the note opened as text", tv.window != nil) else { s.finish() }
        try? await Task.sleep(for: .milliseconds(800))
        let timer = FrameTimer(view: tv)
        let range = max(tv.contentSize.height - tv.bounds.height, 0)
        s.check("the table makes the note long (\(Int(tv.contentSize.height)) pt)", range > 2000)
        // down the table at 1,500 pt a second, then back up
        let frames = await timer.scroll(from: 0, to: range, pointsPerSecond: 1500) + (await timer.scroll(from: range, to: 0, pointsPerSecond: 1500))
        let sorted = frames.sorted(), refresh = 1000.0 / Double(tv.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        let slow = frames.filter { $0 > refresh * 1.5 }.count
        FileHandle.standardError.write(Data("SCROLL \(frames.count) frames, median \(String(format: "%.1f", sorted[sorted.count / 2])) ms, worst \(String(format: "%.1f", sorted.last ?? 0)) ms, \(slow) slower than 1.5 × the \(String(format: "%.1f", refresh)) ms refresh\n".utf8))
        s.check("scrolling the table drops no more than 2% of the frames (\(slow) of \(frames.count))", Double(slow) <= Double(frames.count) * 0.02)
        s.finish()
    }
}

/// Scrolls a scroll view a step a frame and reports how long each frame was.
@MainActor private final class FrameTimer: NSObject {
    private let view: UIScrollView
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var frames: [Double] = []
    private var offset: CGFloat = 0, target: CGFloat = 0, speed: CGFloat = 0
    private var done: CheckedContinuation<[Double], Never>?

    init(view: UIScrollView) { self.view = view }

    func scroll(from start: CGFloat, to end: CGFloat, pointsPerSecond: CGFloat) async -> [Double] {
        offset = start; target = end; speed = pointsPerSecond; frames = []; last = nil
        view.contentOffset.y = start
        return await withCheckedContinuation { continuation in
            done = continuation
            link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        if let last { frames.append((link.timestamp - last) * 1000) }
        let dt = last.map { link.timestamp - $0 } ?? 0
        last = link.timestamp
        offset += (target >= offset ? 1 : -1) * speed * CGFloat(dt)
        let finished = target >= view.contentOffset.y ? offset >= target : offset <= target
        view.contentOffset.y = finished ? target : offset
        if finished { link.invalidate(); done?.resume(returning: frames); done = nil }
    }
}
#endif
