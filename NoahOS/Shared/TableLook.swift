#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// How a Markdown table looks in a note: a grid that is as wide as the text, whose columns share that width and whose rows are as
/// tall as the text that wraps in their cells, each cell shown formatted (`**bold**` is bold, `[[a link]]` is a link). Made by
/// `LivePreviewStyler` for the lines of a table and drawn by `PreviewFragment` in the room those lines leave; the Markdown stays
/// the text underneath.
final class TableLook {
    typealias Cell = MarkdownTable.Cell

    /// As drawn, in points.
    let size: CGSize
    let columnWidths: [CGFloat]
    let rowHeights: [CGFloat]
    /// Where each column and each row starts, from the table's top left, and where the last ends: one more than there are of them.
    private let columnEdges: [CGFloat]
    private let rowEdges: [CGFloat]
    private let text: [[CellText]]
    private let typography: Typography
    /// The cell that is being edited: it is tinted, and its text is not drawn, the text view over it shows that.
    let activeCell: Cell?

    private static let corner = Radius.small

    /// The table laid out in a column `width` wide.
    init(_ table: MarkdownTable, width: CGFloat, typography: Typography, activeCell: Cell? = nil) {
        let styler = LivePreviewStyler(typography: typography)
        styler.isCell = true
        let cells = table.rows.enumerated().map { r, row in
            row.enumerated().map { c, source in Self.formatted(source, header: r == 0, alignment: table.alignments[c], with: styler) }
        }
        let padX = typography.tableCellPaddingX, padY = typography.tableCellPaddingY
        let line = typography.lineHeight(.body)
        let natural = (0..<table.columnCount).map { c in (cells.map { $0[c].size().width }.max() ?? 0).rounded(.up) + 2 * padX }
        let widths = TableLayout.columnWidths(wanting: natural, minimum: typography.tableMinColumn, in: width)
        // each cell is laid out as the text view over it lays it out (TextKit 2, no padding in the line), so that what is drawn and
        // what is edited are in the same place to the point
        let laidOut = cells.map { row in row.enumerated().map { c, cell in CellText(cell, width: widths[c] - 2 * padX) } }
        let heights = laidOut.map { row in max(row.map(\.height).max() ?? line, line) + 2 * padY }
        self.typography = typography; self.activeCell = activeCell; text = laidOut
        columnWidths = widths; rowHeights = heights
        columnEdges = Self.edges(of: widths); rowEdges = Self.edges(of: heights)
        size = CGSize(width: columnEdges.last ?? 0, height: rowEdges.last ?? 0)
    }

    private static func edges(of lengths: [CGFloat]) -> [CGFloat] {
        lengths.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1) }
    }

    /// A cell's Markdown as the text it shows: styled as it is in a note, a header bold, aligned as its column is.
    private static func formatted(_ source: String, header: Bool, alignment: MarkdownTable.Alignment, with styler: LivePreviewStyler) -> NSAttributedString {
        let storage = NSTextStorage(string: MarkdownTable.text(ofCell: source))
        styler.restyleAll(storage, selection: NSRange(location: NSNotFound, length: 0))   // no caret: no link shows its address
        finish(storage, header: header, alignment: alignment)
        // finished, a link is drawn by its own colour and underline: TextKit draws the link attribute in the system's blue, whatever its text's colour is
        storage.removeAttribute(.link, range: NSRange(location: 0, length: storage.length))
        return storage
    }

    /// What a cell's text has over text in a note, once it is styled: a header is bold, and the column sets the alignment.
    static func finish(_ storage: NSTextStorage, header: Bool, alignment: MarkdownTable.Alignment) {
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.font, in: whole) { value, run, _ in
            if let font = value as? PlatformFont, header { storage.addAttribute(.font, value: font.with(bold: true), range: run) }
        }
        storage.enumerateAttribute(.paragraphStyle, in: whole) { value, run, _ in
            storage.addAttribute(.paragraphStyle, value: aligned(value as? NSParagraphStyle, alignment), range: run)
        }
        // a link is underlined and in the link colour, as the text view draws it (it does that for the link attribute, which is not drawn here)
        storage.enumerateAttribute(.link, in: whole) { value, run, _ in
            if value != nil { storage.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: Palette.link], range: run) }
        }
    }

    /// The same for the attributes new text in a cell is typed with.
    static func finish(typing attributes: [NSAttributedString.Key: Any], header: Bool, alignment: MarkdownTable.Alignment) -> [NSAttributedString.Key: Any] {
        var a = attributes
        if header, let font = a[.font] as? PlatformFont { a[.font] = font.with(bold: true) }
        a[.paragraphStyle] = aligned(a[.paragraphStyle] as? NSParagraphStyle, alignment)
        return a
    }

    /// The text of a cell that is edited, styled as it is drawn (a link shows its address where the selection is in it), and the attributes new
    /// text is typed with.
    static func restyle(_ storage: NSTextStorage, with styler: LivePreviewStyler, selection: NSRange, header: Bool, alignment: MarkdownTable.Alignment) -> [NSAttributedString.Key: Any] {
        styler.restyleAll(storage, selection: selection)
        finish(storage, header: header, alignment: alignment)
        return finish(typing: styler.typingAttributes(in: storage, caret: selection.location), header: header, alignment: alignment)
    }

    private static func aligned(_ style: NSParagraphStyle?, _ alignment: MarkdownTable.Alignment) -> NSParagraphStyle {
        let copy = (style?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        copy.alignment = alignment == .center ? .center : alignment == .right ? .right : .left
        return copy
    }

    // MARK: Where things are, relative to the table's top left

    func rect(of cell: Cell) -> CGRect {
        CGRect(x: columnEdges[cell.column], y: rowEdges[cell.row], width: columnWidths[cell.column], height: rowHeights[cell.row])
    }

    func cell(at point: CGPoint) -> Cell? {
        guard point.x >= 0, point.y >= 0, point.x < size.width, point.y < size.height else { return nil }
        return Cell(row: Self.index(containing: point.y, in: rowEdges), column: Self.index(containing: point.x, in: columnEdges))
    }

    /// The row or column that holds `position`, given where they start and end (`edges`): the last one for a position at or past its end.
    private static func index(containing position: CGFloat, in edges: [CGFloat]) -> Int {
        var low = 0, high = edges.count - 1      // the first edge past the position is the end of the one that holds it
        while low < high {
            let middle = (low + high) / 2
            if edges[middle] > position { high = middle } else { low = middle + 1 }
        }
        return min(max(low - 1, 0), edges.count - 2)
    }

    /// The rows that reach into the part of the table from `top` to `bottom` (from the table's top): the ones whose text has to be drawn.
    private func rows(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        guard bottom > top else { return 0..<0 }
        return Self.index(containing: top, in: rowEdges) ..< Self.index(containing: bottom, in: rowEdges) + 1
    }

    // MARK: Lines between rows and between columns

    /// The line between rows nearest to `y` (from the table's top): 1 is the top of the second row, `rowCount` the table's bottom.
    /// The header's top is not one, for the header stays first.
    func rowBoundary(near y: CGFloat) -> Int {
        (1...rowHeights.count).min { abs(rowBoundaryY($0) - y) < abs(rowBoundaryY($1) - y) } ?? 1
    }

    func rowBoundaryY(_ boundary: Int) -> CGFloat { rowEdges[min(boundary, rowHeights.count)] }

    /// The line between columns nearest to `x`: 0 is the table's left edge, `columnCount` its right.
    func columnBoundary(near x: CGFloat) -> Int {
        (0...columnWidths.count).min { abs(columnBoundaryX($0) - x) < abs(columnBoundaryX($1) - x) } ?? 0
    }

    func columnBoundaryX(_ boundary: Int) -> CGFloat { columnEdges[min(boundary, columnWidths.count)] }

    // MARK: Drawing

    /// Draws the table with its top left at `origin`, in a flipped graphics context; selected, with a ring round it.
    func draw(at origin: CGPoint, isSelected: Bool) {
        let frame = CGRect(origin: origin, size: size)
        preservingGraphicsState {
            PlatformPath.rounded(frame, radius: Self.corner).addClip()
            Palette.label.withAlphaComponent(Palette.Fill.faint).setFill()
            PlatformPath(rect: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: rowHeights[0])).fill()
            if let active = activeCell {   // a tint, not a border: nothing moves when a cell is entered
                Palette.accent.withAlphaComponent(Palette.Fill.tint).setFill()
                PlatformPath(rect: rect(of: active).offsetBy(dx: origin.x, dy: origin.y)).fill()
            }
            Palette.separator.setStroke()
            let grid = PlatformPath()
            grid.lineWidth = 0.5
            var x = frame.minX
            for w in columnWidths.dropLast() { x += w; grid.addSegment(from: CGPoint(x: x, y: frame.minY), to: CGPoint(x: x, y: frame.maxY)) }
            // only the rows in the part being painted: a table is drawn once for each of its rows' fragments, each of which shows its own
            let painted = currentCGContext?.boundingBoxOfClipPath ?? frame
            let shown = rows(from: painted.minY - origin.y, to: painted.maxY - origin.y)
            for r in shown where r > 0 { let y = frame.minY + rowEdges[r]; grid.addSegment(from: CGPoint(x: frame.minX, y: y), to: CGPoint(x: frame.maxX, y: y)) }
            grid.stroke()
            let padX = typography.tableCellPaddingX, padY = typography.tableCellPaddingY
            for r in shown {
                for (c, cell) in text[r].enumerated() where Cell(row: r, column: c) != activeCell {
                    let box = rect(of: Cell(row: r, column: c)).offsetBy(dx: origin.x, dy: origin.y)
                    cell.draw(at: CGPoint(x: box.minX + padX, y: box.minY + padY))
                }
            }
        }
        let width: CGFloat = isSelected ? 3 : 0.5
        (isSelected ? Palette.accent : Palette.separator).setStroke()
        let outline = PlatformPath.rounded(frame.insetBy(dx: width / 2, dy: width / 2), radius: Self.corner)
        outline.lineWidth = width
        outline.stroke()
    }
}

/// Text laid out by TextKit 2 in a column `width` wide, and drawn: a table's cell, a property's name or value.
final class CellText {
    private let content = NSTextContentStorage()
    private let layout = NSTextLayoutManager()

    init(_ text: NSAttributedString, width: CGFloat) {
        let container = NSTextContainer(size: CGSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.textContainer = container
        content.addTextLayoutManager(layout)
        content.textStorage?.setAttributedString(text)
        layout.ensureLayout(for: layout.documentRange)
    }

    /// How high its text is: nothing for none.
    var height: CGFloat {
        content.textStorage?.length == 0 ? 0 : layout.usageBoundsForTextContainer.height.rounded(.up)
    }

    /// Whether `point` (from the text's top left) is on the text itself, on one of its lines, and not in the room beside it.
    func isOnText(_ point: CGPoint) -> Bool {
        var found = false
        layout.enumerateTextSegments(in: layout.documentRange, type: .standard, options: []) { _, frame, _, _ in
            found = frame.contains(point)
            return !found
        }
        return found
    }

    /// Draws the text with its top left at `origin`, in a flipped graphics context.
    func draw(at origin: CGPoint) {
        guard content.textStorage?.length ?? 0 > 0, let context = currentCGContext else { return }
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
            fragment.draw(at: CGPoint(x: origin.x + fragment.layoutFragmentFrame.minX, y: origin.y + fragment.layoutFragmentFrame.minY), in: context)
            return true
        }
    }
}

