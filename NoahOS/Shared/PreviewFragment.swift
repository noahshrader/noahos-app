#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// What a line needs drawn that text attributes cannot do: the bullet or checkbox that stands in for a hidden list
/// marker, a quote's bar, a rule, a code block's background. Carried as an attribute on the line's text and drawn by
/// `PreviewFragment`.
/// Where a line is in its code block's box: which corners are round, and how much of the line's own height is outside the box
/// (the margin that sets the box apart from the text above and below it).
struct CodeBlockShape: Equatable {
    var roundsTop = false, roundsBottom = false
    var gapTop: CGFloat = 0, gapBottom: CGFloat = 0
    /// The line holds the block's copy button (`CodeBlock.copyLine`), which it draws while `CodeCopyButton` says the button is shown.
    var holdsCopy = false
}

/// The code block whose copy button is shown, by where the line that holds it starts, and whether it says the code was just copied. The fragments read it as they
/// draw, so that the button shows, hides or changes by drawing its line again, not by styling it: a line styled again is measured again, and TextKit 2, which
/// only estimates the height of the text it has not laid out, then moves what is shown, as the caret is put in the block.
final class CodeCopyButton {
    enum Look { case ready, copied }
    fileprivate(set) var lineStart: Int?
    fileprivate(set) var copied = false

    /// What the line that starts at `offset` draws of the button, if it is the line of the one shown.
    func look(atLine offset: Int?) -> Look? { offset != nil && offset == lineStart ? (copied ? .copied : .ready) : nil }

    /// Shows the button of the line that starts at `lineStart` (none, with nil). Returns the lines to draw again, by their starts: the one that showed it and the one that does.
    func show(atLine lineStart: Int?, copied: Bool) -> [Int] {
        guard lineStart != self.lineStart || copied != self.copied else { return [] }
        defer { self.lineStart = lineStart; self.copied = copied }
        return Array(Set([self.lineStart, lineStart].compactMap { $0 }))
    }
}

final class PreviewDecoration: NSObject {
    enum Kind {
        case bullet, task(checked: Bool), quote(depth: Int), rule, codeBlock(CodeBlockShape)
        /// A heading with something under it, which a chevron in the margin folds away. `key` is `FoldableHeading.key`.
        case heading(level: Int, key: String, isFolded: Bool)
        /// A line that is only an embedded file: the file is drawn in the room the line leaves above its text.
        case embed(EmbedLook, isSelected: Bool)
        /// A line of a Markdown table that is one of its rows: the line is as tall as the row and draws the part of the table that is its row (the
        /// delimiter line has no row and no height). A table is a fragment for each row, not one as tall as the table, so that only the rows in sight
        /// are drawn as it scrolls.
        case table(TableLook, row: Int, isSelected: Bool)
        /// The first line of a Mermaid diagram's code block, while the caret is not in the block: the diagram is drawn in the room the line
        /// leaves, and the lines under it are hidden.
        case mermaid(MermaidLook)
        /// The first line of the note's frontmatter, when it is shown as properties: they are drawn in the room the line leaves, and the
        /// lines under it are hidden.
        case properties(PropertiesLook)
    }

    static let key = NSAttributedString.Key("noahos.previewDecoration")

    let kind: Kind
    let indent: CGFloat      // for list items: the item's own indentation, before its bullet
    let typography: Typography   // the sizes of what is drawn follow the text's
    init(_ kind: Kind, indent: CGFloat = 0, typography: Typography) { self.kind = kind; self.indent = indent; self.typography = typography }
}

/// An inline code span's box: a grey rounded rectangle with room at each side of the text. The room is a gap (kerning) that the hidden
/// markers carry, and the box is drawn under the text by `PreviewFragment`, from this attribute on the span's text.
final class InlineCodeLook: NSObject {
    static let key = NSAttributedString.Key("noahos.inlineCode")
    let padding: CGFloat, radius: CGFloat, font: PlatformFont
    /// A font in which a backtick is `padding` wide: the room at a side of the box is the width of a hidden marker.
    let roomFont: PlatformFont
    init(_ typography: Typography) {
        padding = typography.inlineCodePadding; radius = typography.inlineCodeRadius; font = typography.platformFont(.code)
        let unit = ("`" as NSString).size(withAttributes: [.font: font.resized(to: 100)]).width / 100
        roomFont = font.resized(to: unit > 0 ? padding / unit : 1)
        super.init()
    }

    /// The box of text from `x0` to `x1` (the room at its sides included), on a line whose baseline is at `baseline`.
    func box(from x0: CGFloat, to x1: CGFloat, baseline: CGFloat) -> CGRect {
        CGRect(x: x0, y: baseline - font.ascender - 1, width: x1 - x0, height: font.ascender - font.descender + 2)
    }

    func fill(_ box: CGRect) {
        Palette.label.withAlphaComponent(Palette.Fill.soft).setFill()
        PlatformPath.rounded(box, radius: radius).fill()
    }
}

/// Which foldable heading the pointer is over (its `FoldableHeading.key`): its chevron shows while it is.
final class FoldHover {
    var key: String?
}

/// A paragraph's layout fragment, drawing its `PreviewDecoration` around the text TextKit lays out.
final class PreviewFragment: NSTextLayoutFragment {
    /// The room between the text view's edge and its text, where a heading's chevron is.
    static let gutter: CGFloat = 20
    /// The padding a text container leaves at the side of its lines (`NSTextContainer`'s own default, which the editors keep).
    static let linePadding: CGFloat = 5
    /// How far a code block's box reaches past the text on each side.
    private static let boxOverhang: CGFloat = 4

    /// The room between the text view's edge and where its text starts, which what is drawn above the text (a note's title) is in line with.
    static var textLeading: CGFloat { gutter + linePadding }

    var hover: FoldHover?
    var copyButton: CodeCopyButton?

    var decoration: PreviewDecoration? {
        (textElement as? NSTextParagraph).flatMap { paragraph in
            paragraph.attributedString.length > 0 ? paragraph.attributedString.attribute(PreviewDecoration.key, at: 0, effectiveRange: nil) as? PreviewDecoration : nil
        }
    }

    private var container: (padding: CGFloat, width: CGFloat) {
        let c = textLayoutManager?.textContainer
        return (c?.lineFragmentPadding ?? Self.linePadding, c?.size.width ?? layoutFragmentFrame.width)
    }

    /// First text line, relative to the fragment.
    private var firstLine: CGRect { textLineFragments.first?.typographicBounds ?? CGRect(x: 0, y: 0, width: 0, height: 20) }

    /// The paragraph's own height: the fragment's without the empty line TextKit puts under a last paragraph that ends with a line break (where the caret goes
    /// next), and without the room under it (a line before a heading carries the heading's room above it as its paragraph spacing). What is drawn over the
    /// paragraph, a code block's box and a quote's bar, would otherwise take them in.
    private var paragraphHeight: CGFloat {
        textLineFragments.last { $0.characterRange.length > 0 }?.typographicBounds.maxY ?? layoutFragmentFrame.height
    }

    /// Where the middle of a bullet or checkbox goes, relative to the fragment: level with the middle of the text's lower-case
    /// letters. The line is taller than its text (see `Typography.lineHeight`) and the text sits at its bottom, so the middle of the
    /// line is too high. The baseline is worked out from the role's font and not read from the line's glyphs: a list item with
    /// nothing after its marker has only hidden characters on it, and TextKit puts their baseline at the line's very bottom, which
    /// would put the marker lower until the first letter is typed. Not private: `-devMarkers` reads it.
    var markerMidY: CGFloat {
        guard let line = textLineFragments.first, let d = decoration else { return firstLine.midY }
        var role = Typography.Role.body
        if case .heading(let level, _, _) = d.kind { role = .heading(level) }
        let baseline = (line.typographicBounds.maxY + d.typography.platformFont(role).descender).rounded()
        return baseline - d.typography.size(role) * 0.35
    }

    /// TextKit 2 trims a fragment's frame to its text, so the frame does not start at the container's left edge. This is
    /// how far that edge is to the left of the fragment's own origin.
    private var leftEdge: CGFloat { -layoutFragmentFrame.minX }

    /// The checkbox's hit area, relative to the fragment.
    var checkboxRect: CGRect? {
        guard let d = decoration, case .task = d.kind else { return nil }
        let side = d.typography.checkboxSide
        return CGRect(x: leftEdge + container.padding + d.indent, y: markerMidY - side / 2, width: side, height: side)
    }

    /// The embedded file this fragment shows, if it is one.
    var embedLook: EmbedLook? {
        guard let d = decoration, case .embed(let look, _) = d.kind else { return nil }
        return look
    }

    /// The embedded picture or card, relative to the fragment: at the top of it, above the line's text.
    var embedRect: CGRect? {
        embedLook.map { CGRect(origin: objectOrigin, size: $0.size) }
    }

    /// Where a picture, card or table is drawn, relative to the fragment: at the top of it, where the text starts.
    private var objectOrigin: CGPoint { CGPoint(x: leftEdge + container.padding, y: 0) }

    /// The table this fragment is a row of, if it is.
    var tableLook: TableLook? {
        guard let d = decoration, case .table(let look, _, _) = d.kind else { return nil }
        return look
    }

    /// The whole table, relative to the fragment, which is one of its rows: the table starts above it by the rows before.
    var tableRect: CGRect? {
        guard let d = decoration, case .table(let look, let row, _) = d.kind else { return nil }
        return CGRect(origin: CGPoint(x: objectOrigin.x, y: -look.rowBoundaryY(row)), size: look.size)
    }

    /// The diagram this fragment is the first line of, if it is.
    var mermaidLook: MermaidLook? {
        guard let d = decoration, case .mermaid(let look) = d.kind else { return nil }
        return look
    }

    /// The diagram's room, relative to the fragment.
    var mermaidRect: CGRect? {
        mermaidLook.map { CGRect(origin: objectOrigin, size: $0.size) }
    }

    /// The properties this fragment draws, if it is the first line of them.
    var propertiesLook: PropertiesLook? {
        guard let d = decoration, case .properties(let look) = d.kind else { return nil }
        return look
    }

    /// The properties box, relative to the fragment: reaching a little past the text on each side, as a code block's box does.
    var propertiesRect: CGRect? {
        propertiesLook.map { CGRect(origin: CGPoint(x: objectOrigin.x - PropertiesLook.overhang, y: objectOrigin.y), size: $0.size) }
    }

    /// What this fragment draws in the room above its text: a picture, a card, a diagram, the properties, or the table's row it is.
    var objectRect: CGRect? {
        if let rect = embedRect { return rect }
        if let look = tableLook { return CGRect(x: objectOrigin.x, y: 0, width: look.size.width, height: layoutFragmentFrame.height) }
        return mermaidRect ?? propertiesRect
    }

    /// A foldable heading's chevron, relative to the fragment: in the margin left of the text.
    var chevronRect: CGRect? {
        guard let d = decoration, case .heading = d.kind else { return nil }
        // centred in the gutter: the room between the text view's edge and the text
        let side = d.typography.chevronSide, gutter = Self.gutter + container.padding
        return CGRect(x: leftEdge + container.padding - gutter / 2 - side / 2, y: markerMidY - side / 2, width: side, height: side)
    }

    /// Where this fragment's text starts in the document.
    var documentOffset: Int? {
        textLayoutManager?.textContentManager.map { $0.offset(from: $0.documentRange.location, to: rangeInElement.location) }
    }

    /// A line of a code block's box, whichever it is.
    var isInCodeBlock: Bool {
        if case .codeBlock = decoration?.kind { return true }
        return false
    }

    /// The block's copy button, relative to the fragment, when this line holds it and it is shown.
    var copyRect: CGRect? { copyButton?.look(atLine: documentOffset) == nil ? nil : copyBox }

    /// Where the block's copy button is, relative to the fragment, when this line holds it, shown or not: in the top right corner of the box, as far from its top as from
    /// its right edge, which is the room the box leaves above its first line of code (`Typography.codeBlockPadding`), so that it is where that room already is.
    private var copyBox: CGRect? {
        guard case .codeBlock(let shape)? = decoration?.kind, shape.holdsCopy, let typography = decoration?.typography else { return nil }
        let side = typography.copySide, gap = typography.codeBlockPadding
        let boxRight = leftEdge + container.width - container.padding + Self.boxOverhang
        // the line under hidden fences starts at that room; a line that is the box's top itself (its fences shown) is given it, as far as the line is tall enough
        let top = shape.roundsTop ? min(gap, max(0, layoutFragmentFrame.height - side)) : 0
        return CGRect(x: boxRight - gap - side, y: top, width: side, height: side)
    }

    /// The key of the heading this fragment shows, if it can be folded.
    var foldKey: String? {
        guard let d = decoration, case .heading(_, let key, _) = d.kind else { return nil }
        return key
    }

    override var renderingSurfaceBounds: CGRect {
        let margin = Self.gutter   // where the chevron is
        var bounds = super.renderingSurfaceBounds.union(CGRect(x: leftEdge - margin, y: 0, width: container.width + margin, height: layoutFragmentFrame.height))
        if let copy = copyBox { bounds = bounds.union(copy) }
        return objectRect.map(bounds.union) ?? bounds
    }

    /// The text segments of the spans of this paragraph that carry `key` (inline code, a link chip), one for each line a span is on, in the drawing context's own coordinates: the
    /// span's look, its left and right ends (with `room` at the ends the span itself starts or ends at: the room is a gap in the hidden markers beside it, so what is drawn reaches into it only
    /// there), the baseline, and whether it is the span's first, and whether its last. Where the text is is read from the layout (the text segments the caret and the selection are made from), not worked out
    /// from the glyphs.
    private func inlineSegments<Look: AnyObject>(of key: NSAttributedString.Key, as _: Look.Type, at point: CGPoint, in context: CGContext, room: (Look) -> (leading: CGFloat, trailing: CGFloat),
                                                 _ body: (_ look: Look, _ font: PlatformFont, _ left: CGFloat, _ right: CGFloat, _ baseline: CGFloat, _ isFirst: Bool, _ isLast: Bool) -> Void) {
        guard let element = textElement as? NSTextParagraph, let layout = textLayoutManager, let elementStart = element.elementRange?.location, element.attributedString.length > 0 else { return }
        let text = element.attributedString
        var spans: [(range: NSRange, look: Look, font: PlatformFont)] = []
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let look = value as? Look { spans.append((range, look, text.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont ?? .systemFont(ofSize: 15))) }
        }
        guard !spans.isEmpty else { return }
        let origin = layoutFragmentFrame.origin
        withDrawingContext(context) { for (span, look, font) in spans {
            guard let start = layout.location(elementStart, offsetBy: span.location),
                  let end = layout.location(start, offsetBy: span.length), let range = NSTextRange(location: start, end: end) else { continue }
            let room = room(look)
            layout.enumerateTextSegments(in: range, type: .standard, options: []) { segment, frame, baselineOffset, _ in
                let startsSpan = segment.map { $0.location.compare(start) == .orderedSame } ?? true
                let endsSpan = segment.map { $0.endLocation.compare(end) == .orderedSame } ?? true
                let left = frame.minX - (startsSpan ? room.leading : 0), right = frame.maxX + (endsSpan ? room.trailing : 0)
                body(look, font, point.x + left - origin.x, point.x + right - origin.x, point.y + frame.minY - origin.y + baselineOffset, startsSpan, endsSpan)
                return true
            }
        } }
    }

    /// The boxes of the inline code in this paragraph, under the text.
    private func drawInlineCode(at point: CGPoint, in context: CGContext) {
        inlineSegments(of: InlineCodeLook.key, as: InlineCodeLook.self, at: point, in: context, room: { ($0.padding, $0.padding) }) { look, _, left, right, baseline, _, _ in
            look.fill(look.box(from: left, to: right, baseline: baseline))
        }
    }

    /// The capsules of the link chips in this paragraph, under the text, the icon in the room at the start of each, and the ellipsis at the end of one that is cut.
    private func drawLinkChips(at point: CGPoint, in context: CGContext) {
        inlineSegments(of: LinkChipLook.key, as: LinkChipLook.self, at: point, in: context, room: { ($0.metrics.leadingRoom, $0.trailingRoom) }) { look, font, left, right, baseline, isFirst, isLast in
            let capsule = look.capsule(from: left, to: right, baseline: baseline, font: font)
            look.fill(capsule)
            if isFirst { look.drawIcon(in: capsule) }
            if isLast, look.isCut { look.drawEllipsis(in: capsule, baseline: baseline, font: font) }
        }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        drawInlineCode(at: point, in: context)
        drawLinkChips(at: point, in: context)
        guard let decoration else { super.draw(at: point, in: context); return }
        let (padding, width) = container
        let line = firstLine
        let left = point.x + leftEdge           // the container's left edge, in the drawing context

        if case .codeBlock(let shape) = decoration.kind { drawBox(shape, left: left, padding: padding, width: width, top: point.y, height: paragraphHeight, in: context) }
        super.draw(at: point, in: context)

        withDrawingContext(context) {
        switch decoration.kind {
        case .bullet:
            Palette.label.setFill()
            let d = decoration.typography.bulletDiameter
            PlatformPath.oval(in: CGRect(x: left + padding + decoration.indent + decoration.typography.bulletInset, y: point.y + markerMidY - d / 2, width: d, height: d)).fill()
        case .task(let checked):
            if let rect = checkboxRect, let image = decoration.typography.checkboxImage(checked: checked) {
                image.draw(centeredIn: rect.offsetBy(dx: point.x, dy: point.y))   // the symbol's own proportions, centred in the hit area
            }
        case .embed(let look, let isSelected):
            if let rect = embedRect { look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY), isSelected: isSelected) }
        case .table(let look, _, let isSelected):
            // the whole table is drawn from where it starts, and only this row of it shows: the rest is for the fragments of the other rows
            if let rect = tableRect, let row = objectRect {
                context.saveGState()
                defer { context.restoreGState() }
                context.clip(to: row.offsetBy(dx: point.x, dy: point.y))
                look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY), isSelected: isSelected)
            }
        case .mermaid(let look):
            if let rect = mermaidRect { look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY), in: context) }
        case .properties(let look):
            if let rect = propertiesRect { look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY)) }
        case .quote(let depth):
            Palette.accent.setFill()
            for level in 0..<depth {
                PlatformPath.rounded(CGRect(x: left + padding + CGFloat(level) * decoration.typography.quoteStep + 2, y: point.y, width: 3, height: paragraphHeight), radius: 1.5).fill()
            }
        case .rule:
            Palette.separator.setFill()
            PlatformPath(rect: CGRect(x: left + padding, y: point.y + line.midY - 0.5, width: width - 2 * padding, height: 1)).fill()
        case .heading(_, let key, let isFolded):
            // folded: always shown, pointing right; open: only while the pointer is over the heading
            guard isFolded || hover?.key == key, let rect = chevronRect else { break }
            PlatformImage.symbol(isFolded ? "chevron.right" : "chevron.down", pointSize: decoration.typography.chevronSymbol, weight: .semibold,
                                 colors: [Palette.secondaryLabel], description: isFolded ? "Folded" : "Open")?
                .draw(centeredIn: rect.offsetBy(dx: point.x, dy: point.y))   // the symbol's own proportions, centred in the hit area
        case .codeBlock(let shape):
            if shape.holdsCopy, let look = copyButton?.look(atLine: documentOffset), let rect = copyBox { drawCopyButton(look, in: rect.offsetBy(dx: point.x, dy: point.y)) }
        }
        }
    }

    /// The copy button: the box's own colour, as solid as the page and the box together make it (the text under it does not show through), with the symbol of
    /// a toolbar's icons in it.
    private func drawCopyButton(_ copy: CodeCopyButton.Look, in rect: CGRect) {
        guard let typography = decoration?.typography else { return }
        let square = PlatformPath.rounded(rect, radius: typography.codeBlockRadius)
        Palette.page.setFill()
        square.fill()
        Self.boxFill.setFill()
        square.fill()
        PlatformImage.symbol(copy == .copied ? "checkmark" : "doc.on.doc", pointSize: Glyph.toolbar, weight: .regular,
                             colors: [Palette.label], description: copy == .copied ? "Copied" : "Copy code")?
            .draw(centeredIn: rect)      // the symbol's own proportions, centred in the hit area
    }

    /// A code block's box.
    private static var boxFill: PlatformColor { Palette.label.withAlphaComponent(Palette.Fill.faint) }

    /// This line's part of its code block's box: one rounded rectangle across the block, clipped to the line, so that the corners
    /// are only round where the block starts and ends.
    private func drawBox(_ shape: CodeBlockShape, left: CGFloat, padding: CGFloat, width: CGFloat, top: CGFloat, height: CGFloat, in context: CGContext) {
        guard let radius = decoration?.typography.codeBlockRadius else { return }
        let rows = CGRect(x: left + padding - Self.boxOverhang, y: top + shape.gapTop, width: width - 2 * padding + 2 * Self.boxOverhang, height: height - shape.gapTop - shape.gapBottom)
        // the box is the whole block's; an edge that is not the block's end is left to the line beyond, outside the clip
        var shown = rows
        if !shape.roundsTop { shown.origin.y -= 2 * radius; shown.size.height += 2 * radius }
        if !shape.roundsBottom { shown.size.height += 2 * radius }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rows)
        withDrawingContext(context) {
            Self.boxFill.setFill()
            PlatformPath.rounded(shown, radius: radius).fill()
        }
    }
}
