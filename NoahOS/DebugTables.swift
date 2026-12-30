#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devTables` (with `-devWorkspace` and `-devNote` on a disposable workspace: `Notes/Tables.md`, a note with an
    /// Obsidian-style table of three columns and seven rows, a heading, a table with aligned columns and a last line) checks tables:
    /// drawn as a grid whose lines under the first have no height, a cell edited in place and written into the note's text as it is
    /// typed, Tab and Return to go on (and to make a row at the end), one undo step for what was done in a cell, and a table made
    /// by the toolbar's button, and that a long table is laid out and drawn (into a screenful) fast enough to be scrolled. Real clicks and drags cannot be made here; what a click does is `TableCellEditing.edit` (the session's, `TableCellSession.edit`).
    func runTablesScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let layout = tv.textLayoutManager, let content = tv.textContentStorage else {
                s.check("editor became ready", false); s.finish()
            }
            func settle() async { try? await Task.sleep(for: .milliseconds(400)) }
            await settle()
            let cells = tv.cells
            typealias Cell = TableLook.Cell
            @MainActor func block(_ n: Int = 0) -> TableBlock? { cells.tables().flatMap { $0.indices.contains(n) ? $0[n] : nil } }
            @MainActor func fragment(of block: TableBlock) -> PreviewFragment? {
                guard let location = content.location(content.documentRange.location, offsetBy: block.range.location) else { return nil }
                var found: PreviewFragment?
                layout.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { found = $0 as? PreviewFragment; return false }
                return found
            }
            @MainActor func cell(_ r: Int, _ c: Int, in n: Int = 0) -> String? { block(n).map { $0.table.rows[r][c] } }
            @MainActor func command(_ selector: Selector) { cells.view.doCommand(by: selector) }
            @MainActor func type(_ text: String) { cells.view.insertText(text, replacementRange: cells.view.selectedRange()) }

            guard let first = block() else { s.check("the first table was found", false); s.finish() }
            let table = first.table
            s.check("the table has 3 columns and 7 rows, as written (\(table.columnCount) × \(table.rowCount))", table.columnCount == 3 && table.rowCount == 7)
            s.check("it was found as one table, and the second is another", cells.tables()?.count == 2)
            let look = fragment(of: first)?.tableLook
            s.check("its first line is drawn as a table (\(look?.size ?? .zero))", look != nil && (look?.size.height ?? 0) > 100)
            var hidden = false
            if let location = content.location(content.documentRange.location, offsetBy: first.range.location) {
                var seen = 0
                layout.enumerateTextLayoutFragments(from: location, options: [.ensuresLayout]) { f in
                    seen += 1
                    if seen == 2 { hidden = f.layoutFragmentFrame.height < 1; return false }
                    return true
                }
            }
            s.check("the line under the first has no height", hidden)
            let column = ((tv.textContainer?.size.width ?? 0) - 2 * (tv.textContainer?.lineFragmentPadding ?? 0)).rounded(.down)
            s.check("the table is as wide as the text (\(look?.size.width ?? 0) / \(column))", abs((look?.size.width ?? 0) - column) < 1)

            // editing a cell in place
            let start = first.range.location
            cells.edit(Cell(row: 1, column: 1), ofTableAt: start, caret: .end); await settle()
            s.check("a cell is edited in a text view over it", cells.active?.cell == Cell(row: 1, column: 1) && !cells.view.isHidden && tv.window?.firstResponder === cells.view)
            s.check("the text view shows the cell's text (\(cells.view.string))", cells.view.string == cell(1, 1))
            s.check("its cell has a ring in the table", fragment(of: block()!)?.tableLook?.activeCell == Cell(row: 1, column: 1))
            let rowHeight = fragment(of: block()!)?.tableLook?.rowHeights[1] ?? 0
            s.check("it is as high as the row (\(cells.view.frame.height) / \(rowHeight))", abs(cells.view.frame.height - rowHeight) < 0.5)
            type(" plus"); await settle()
            s.check("what is typed is in the note's text at once (\(cell(1, 1) ?? "nil"))", cell(1, 1)?.hasSuffix(" plus") == true && tv.string.contains(" plus"))
            type(" and a good deal more text, enough to wrap onto a couple of lines in this column to see the row grow, and then some more, and still more words to fill it"); await settle()
            let grown = fragment(of: block()!)?.tableLook?.rowHeights[1] ?? 0
            s.check("a longer text makes the row higher (\(rowHeight) → \(grown))", grown > rowHeight + 10)
            s.check("the text view follows its row (\(cells.view.frame.height) / \(grown))", abs(cells.view.frame.height - grown) < 0.5)
            let used = cells.view.textLayoutManager?.usageBoundsForTextContainer.height ?? 0
            s.check("its text fits in it (\(used) + padding in \(cells.view.frame.height))", used + 2 * cells.typography.tableCellPaddingY <= cells.view.frame.height + 1)

            // a wiki link's alias, and a new line, in a cell
            command(#selector(NSResponder.insertTab(_:))); await settle()
            s.check("Tab goes to the next cell (\(String(describing: cells.active?.cell)))", cells.active?.cell == Cell(row: 1, column: 2))
            type("[[A|b]]"); command(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))); type("two"); await settle()
            s.check("a pipe in a link is written escaped, a new line as <br> (\(cell(1, 2) ?? "nil"))", cell(1, 2) == "[[A|b]]<br>two")
            s.check("and that is in the note's text", tv.string.contains("[[A\\|b]]<br>two"))
            s.check("the table is still one table of 7 rows", block()?.table.rowCount == 7 && cells.tables()?.count == 2)

            // Return goes down, and from the last row makes a row
            command(#selector(NSResponder.insertNewline(_:))); await settle()
            s.check("Return goes to the cell below (\(String(describing: cells.active?.cell)))", cells.active?.cell == Cell(row: 2, column: 2))
            for _ in 0..<4 { command(#selector(NSResponder.insertNewline(_:))); await settle() }
            s.check("Return in the last row goes on to a new one (\(String(describing: cells.active?.cell)))", cells.active?.cell == Cell(row: 6, column: 2))
            command(#selector(NSResponder.insertNewline(_:))); await settle()
            s.check("(\(String(describing: cells.active?.cell)), \(block()?.table.rowCount ?? 0) rows)", cells.active?.cell == Cell(row: 7, column: 2) && block()?.table.rowCount == 8)
            command(#selector(NSResponder.insertBacktab(_:))); await settle()
            s.check("Shift-Tab goes back (\(String(describing: cells.active?.cell)))", cells.active?.cell == Cell(row: 7, column: 1))
            s.check("and the ring goes with it (\(String(describing: fragment(of: block()!)?.tableLook?.activeCell)))", fragment(of: block()!)?.tableLook?.activeCell == Cell(row: 7, column: 1))

            if CommandLine.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(40)) }   // to look at

            // one undo step for what was done in a cell
            cells.edit(Cell(row: 0, column: 0), ofTableAt: start, caret: .end); await settle()
            type("One"); type("Two"); type("Three"); await settle()
            s.check("the header's cell has what was typed (\(cell(0, 0) ?? "nil"))", cell(0, 0) == "FocusOneTwoThree")
            cells.close(giveFocusBack: true); await settle()
            s.check("leaving the cell shows nothing of it any more", cells.active == nil && cells.view.isHidden)
            let edited = tv.string
            tv.undoManager?.undo(); await settle()
            s.check("one undo takes back all that was typed in the cell (\(cell(0, 0) ?? "nil"))", cell(0, 0) == "Focus" && tv.string != edited)
            tv.undoManager?.redo(); await settle()
            s.check("and redo brings it back", cell(0, 0) == "FocusOneTwoThree" && tv.string == edited)

            // the other table is not changed, and the text after it is the same
            s.check("the table that was not edited is the same (\(cell(1, 1, in: 1) ?? "nil"))", cell(1, 1, in: 1) == "b" && block(1)?.table.alignments == [.left, .center, .right])
            s.check("the last line is still there", tv.string.hasSuffix("Last line\n") || tv.string.hasSuffix("Last line"))

            // the handles: menus, and dragging a row or a column
            @MainActor func choose(_ grip: TableGrip, _ title: String) -> Bool {
                guard let item = cells.menu(for: grip)?.items.first(where: { $0.title == title }), item.isEnabled, let action = item.target as? MenuAction else { return false }
                action.run(nil); return true
            }
            @MainActor func mouse(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: tv.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: tv.window?.windowNumber ?? 0,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            cells.edit(Cell(row: 3, column: 1), ofTableAt: start, caret: .end); await settle()
            let column1 = fragment(of: block()!)?.tableLook?.rect(of: Cell(row: 0, column: 1)), row3 = fragment(of: block()!)?.tableLook?.rect(of: Cell(row: 3, column: 0))
            s.check("the handles are at the cell's column and row, on the table's edges", !cells.columnGrip.isHidden && !cells.rowGrip.isHidden
                    && abs(cells.columnGrip.frame.midX - cells.view.frame.midX) < 0.5 && abs(cells.rowGrip.frame.midY - cells.view.frame.midY) < 0.5
                    && abs(cells.columnGrip.frame.midY - (cells.view.frame.minY - (row3?.minY ?? 0))) < 0.5 && column1 != nil)
            s.check("Insert Row Below makes a row under the cell's, and goes to its cell", choose(cells.rowGrip, "Insert Row Below"))
            await settle()
            s.check("(\(block()?.table.rowCount ?? 0) rows, \(String(describing: cells.active?.cell)))", block()?.table.rowCount == 9 && cells.active?.cell == Cell(row: 4, column: 1) && cell(4, 0) == "" && cell(3, 0) == "3")
            s.check("Move Row Up", choose(cells.rowGrip, "Move Row Up")); await settle()
            s.check("(\(cell(3, 0) ?? "nil"), \(cell(4, 0) ?? "nil"), \(String(describing: cells.active?.cell)))", cell(3, 0) == "" && cell(4, 0) == "3" && cells.active?.cell == Cell(row: 3, column: 1))
            s.check("Delete Row", choose(cells.rowGrip, "Delete Row")); await settle()
            s.check("(\(block()?.table.rowCount ?? 0) rows, \(cell(3, 0) ?? "nil"))", block()?.table.rowCount == 8 && cell(3, 0) == "3" && cells.active?.cell == Cell(row: 3, column: 1))
            cells.edit(Cell(row: 2, column: 1), ofTableAt: start, caret: .end); await settle()
            s.check("Align Center", choose(cells.columnGrip, "Align Center")); await settle()
            s.check("sets the column's alignment (\(String(describing: block()?.table.alignments)))", block()?.table.alignments == [.natural, .center, .natural])
            s.check("and the menu shows it", cells.menu(for: cells.columnGrip)?.items.first { $0.title == "Align Center" }?.state == .on)
            s.check("Insert Column Right", choose(cells.columnGrip, "Insert Column Right")); await settle()
            s.check("(\(block()?.table.columnCount ?? 0) columns, \(String(describing: cells.active?.cell)))", block()?.table.columnCount == 4 && cells.active?.cell == Cell(row: 2, column: 2))
            s.check("Move Column Left", choose(cells.columnGrip, "Move Column Left")); await settle()
            s.check("Delete Column", choose(cells.columnGrip, "Delete Column")); await settle()
            s.check("takes back what was made (\(cell(2, 1) ?? "nil"), \(String(describing: block()?.table.alignments)))", block()?.table.columnCount == 3 && cell(2, 1) == "Two" && block()?.table.alignments == [.natural, .center, .natural])
            cells.edit(Cell(row: 0, column: 0), ofTableAt: start, caret: .end); await settle()
            s.check("the header's row cannot be moved, deleted or have a row put above it", !cells.rowGrip.isDraggable && !choose(cells.rowGrip, "Insert Row Above") && !choose(cells.rowGrip, "Delete Row"))

            // leaving a cell by clicking elsewhere is one undo step too, and the table is whole
            cells.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .end); await settle()
            let beforeLeaving = tv.string
            tv.undoManager?.removeAllActions()   // so that the undo below is of this and of nothing from before
            type("x"); type("y"); await settle()
            _ = tv.window?.makeFirstResponder(tv); await settle()
            s.check("the cell is left when the text gets the focus (\(cell(1, 0) ?? "nil"))", cells.active == nil && cells.view.isHidden && cell(1, 0) == "1xy")
            tv.undoManager?.undo(); await settle()
            s.check("and one undo takes back what was typed in it", tv.string == beforeLeaving)

            // a long table is laid out fast enough to be made again for every key
            let big = MarkdownTable(rows: (0..<80).map { r in (0..<5).map { c in "Row \(r) cell \(c) has **some** words in it, enough to wrap in a narrow column" } }, alignments: Array(repeating: .natural, count: 5))
            let began = Date()
            for _ in 0..<5 { _ = TableLook(big, width: 713, typography: cells.typography) }
            let each = Date().timeIntervalSince(began) / 5 * 1000
            s.check("a table of 80 rows is laid out in \(Int(each)) ms", each < 150)

            // and drawn fast enough to be scrolled: the text view draws the table again for every frame that shows any of it, with only the part on
            // screen to draw into, so what is off screen must cost nothing
            let bigLook = TableLook(big, width: 713, typography: cells.typography)
            let screen = CGSize(width: 800, height: 900)
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(screen.width * 2), pixelsHigh: Int(screen.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let graphics = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else { s.check("a bitmap to draw into", false); s.finish() }
            func drawing(_ top: CGFloat) -> Double {      // ms to draw the table with its top at `top`, the bitmap being the window onto it
                let context = NSGraphicsContext(cgContext: graphics, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = context
                graphics.saveGState(); defer { graphics.restoreGState() }
                graphics.scaleBy(x: 2, y: 2)
                graphics.clip(to: CGRect(origin: .zero, size: screen))
                let began = Date()
                bigLook.draw(at: CGPoint(x: 40, y: top), isSelected: false)
                return Date().timeIntervalSince(began) * 1000
            }
            _ = drawing(0)
            let drawn = (0..<5).map { drawing(-CGFloat($0) * 1500) }.reduce(0, +) / 5
            s.check("a table of 80 rows (\(Int(bigLook.size.height)) pt high) is drawn into a screenful in \(String(format: "%.1f", drawn)) ms", drawn < 16)

            // the toolbar's bold and link act on the text in the cell, and what is for lines does nothing there
            cells.edit(Cell(row: 1, column: 0), ofTableAt: start, caret: .all); await settle()
            let textBefore = tv.string
            editor.formatting.toggle(.bold); await settle()
            s.check("Bold makes the cell's text bold (\(cell(1, 0) ?? "nil"))", cell(1, 0) == "**1**" && block()?.table.rowCount == 8)
            editor.formatting.toggle(.bullet); editor.formatting.toggleCodeBlock(); editor.insertTable(); await settle()
            s.check("a list, a code block or a table is not made in a cell (\(cell(1, 0) ?? "nil"), \(cells.tables()?.count ?? 0), \(tv.string.count - textBefore.count))", cell(1, 0) == "**1**" && cells.tables()?.count == 2 && tv.string.count == textBefore.count)   // the padding took up the two pairs of asterisks
            editor.formatting.toggle(.bold); await settle()
            s.check("Bold again takes it off (\(cell(1, 0) ?? "nil"))", cell(1, 0) == "1" && tv.string == textBefore)

            // dragging the handle of row 5 up above row 2
            cells.edit(Cell(row: 5, column: 0), ofTableAt: start, caret: .end); await settle()
            let top = cells.columnGrip.frame.midY, left = cells.rowGrip.frame.midX
            let lookNow = fragment(of: block()!)!.tableLook!
            let grab = NSPoint(x: left, y: cells.rowGrip.frame.midY)
            cells.rowGrip.mouseDown(with: mouse(.leftMouseDown, grab))
            let over = NSPoint(x: left + 40, y: top + lookNow.rowBoundaryY(2) + 3)
            cells.rowGrip.mouseDragged(with: mouse(.leftMouseDragged, over))
            s.check("while it is dragged, a line shows where it goes", !cells.dropLine.isHidden && abs(cells.dropLine.frame.midY - (top + lookNow.rowBoundaryY(2))) < 0.5)
            cells.rowGrip.mouseUp(with: mouse(.leftMouseUp, over)); await settle()
            s.check("let go, the row is there (\(cell(2, 0) ?? "nil"), \(cell(3, 0) ?? "nil"), \(cell(6, 0) ?? "nil"))", cell(2, 0) == "5" && cell(3, 0) == "2" && cell(6, 0) == "6" && block()?.table.rowCount == 8)
            s.check("and its cell is the one edited (\(String(describing: cells.active?.cell)))", cells.active?.cell == Cell(row: 2, column: 0) && cells.dropLine.isHidden)
            // a click that does not move opens no drag
            let hold = cells.rowGrip.frame
            cells.rowGrip.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: hold.midX, y: hold.midY)))
            cells.rowGrip.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: hold.midX, y: hold.midY + 1)))
            s.check("a move of a point is not a drag", cells.dropLine.isHidden)
            cells.rowGrip.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: hold.midX, y: hold.midY)))
            // the first column dragged to the end
            let leftGrip = cells.columnGrip.frame
            let toEnd = NSPoint(x: left + lookNow.columnBoundaryX(3) - 4, y: top)
            cells.columnGrip.mouseDown(with: mouse(.leftMouseDown, NSPoint(x: leftGrip.midX, y: leftGrip.midY)))
            cells.columnGrip.mouseDragged(with: mouse(.leftMouseDragged, toEnd))
            cells.columnGrip.mouseUp(with: mouse(.leftMouseUp, toEnd)); await settle()
            s.check("the first column dragged to the end (\(cell(2, 0) ?? "nil"), \(cell(2, 2) ?? "nil"), \(String(describing: block()?.table.alignments)))", cell(2, 2) == "5" && cell(2, 0) == "Five" && block()?.table.alignments == [.center, .natural, .natural])

            // deleting the second table
            cells.edit(Cell(row: 1, column: 1), ofTableAt: block(1)!.range.location, caret: .end); await settle()
            s.check("Delete Table", choose(cells.rowGrip, "Delete Table")); await settle()
            s.check("takes the table and nothing else (\(cells.tables()?.count ?? 0) tables, \(String(tv.string.suffix(40)).debugDescription))", cells.tables()?.count == 1 && !tv.string.contains("| Left") && tv.string.contains("## After\n\n\nLast line") && cells.active == nil)

            // a table made by the toolbar's button, after a line of text
            let at = (tv.string as NSString).range(of: "Last line").upperBound
            tv.setSelectedRange(NSRange(location: at, length: 0))
            let tablesBefore = cells.tables()?.count ?? 0
            editor.insertTable(); await settle()
            s.check("the Table button makes a table (\(cells.tables()?.count ?? 0) tables)", cells.tables()?.count == tablesBefore + 1)
            s.check("with its first cell ready to write in", cells.active?.cell == Cell(row: 0, column: 0) && tv.window?.firstResponder === cells.view)
            type("Name"); command(#selector(NSResponder.insertTab(_:))); type("Kind"); await settle()
            s.check("which is written in the text (\(String(tv.string.suffix(80)).debugDescription))", tv.string.contains("| Name | Kind |"))
            cells.close(giveFocusBack: true)
            s.finish()
        }
    }
}
#endif
