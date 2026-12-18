import AppKit

/// What a line needs drawn that text attributes cannot do: the bullet or checkbox that stands in for a hidden list
/// marker, a quote's bar, a rule, a code block's background. Carried as an attribute on the line's text and drawn by
/// `PreviewFragment`.
/// Where a line is in its code block's box: which corners are round, and how much of the line's own height is outside the box
/// (the margin that sets the box apart from the text above and below it).
struct CodeBlockShape: Equatable {
    var roundsTop = false, roundsBottom = false
    var gapTop: CGFloat = 0, gapBottom: CGFloat = 0
}

final class PreviewDecoration: NSObject {
    enum Kind {
        case bullet, task(checked: Bool), quote(depth: Int), rule, codeBlock(CodeBlockShape)
        /// A heading with something under it, which a chevron in the margin folds away. `key` is `FoldableHeading.key`.
        case heading(level: Int, key: String, isFolded: Bool)
        /// A line that is only an embedded file: the file is drawn in the room the line leaves above its text.
        case embed(EmbedLook, isSelected: Bool)
        /// The first line of a Markdown table: the table is drawn in the room the line leaves, and the lines under it are hidden.
        case table(TableLook, isSelected: Bool)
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
    let padding: CGFloat, radius: CGFloat, font: NSFont
    /// A font in which a backtick is `padding` wide: the room at a side of the box is the width of a hidden marker.
    let roomFont: NSFont
    init(_ typography: Typography) {
        padding = typography.inlineCodePadding; radius = typography.inlineCodeRadius; font = typography.nsFont(.code)
        let unit = ("`" as NSString).size(withAttributes: [.font: NSFont(descriptor: font.fontDescriptor, size: 100) ?? font]).width / 100
        roomFont = NSFont(descriptor: font.fontDescriptor, size: unit > 0 ? padding / unit : 1) ?? font
        super.init()
    }

    /// The box of text from `x0` to `x1` (the room at its sides included), on a line whose baseline is at `baseline`.
    func box(from x0: CGFloat, to x1: CGFloat, baseline: CGFloat) -> CGRect {
        CGRect(x: x0, y: baseline - font.ascender - 1, width: x1 - x0, height: font.ascender - font.descender + 2)
    }

    func fill(_ box: CGRect) {
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
    }
}

/// Which foldable heading the pointer is over (its `FoldableHeading.key`): its chevron shows while it is.
final class FoldHover {
    var key: String?
}

/// A paragraph's layout fragment, drawing its `PreviewDecoration` around the text TextKit lays out.
final class PreviewFragment: NSTextLayoutFragment {
    var hover: FoldHover?

    var decoration: PreviewDecoration? {
        (textElement as? NSTextParagraph).flatMap { paragraph in
            paragraph.attributedString.length > 0 ? paragraph.attributedString.attribute(PreviewDecoration.key, at: 0, effectiveRange: nil) as? PreviewDecoration : nil
        }
    }

    private var container: (padding: CGFloat, width: CGFloat) {
        let c = textLayoutManager?.textContainer
        return (c?.lineFragmentPadding ?? 5, c?.size.width ?? layoutFragmentFrame.width)
    }

    /// First text line, relative to the fragment.
    private var firstLine: CGRect { textLineFragments.first?.typographicBounds ?? CGRect(x: 0, y: 0, width: 0, height: 20) }

    /// Where the middle of a bullet or checkbox goes, relative to the fragment: level with the middle of the text's lower-case
    /// letters. The line is taller than its text (see `Typography.lineHeight`) and the text sits at its bottom, so the middle of the
    /// line is too high. The baseline is worked out from the role's font and not read from the line's glyphs: a list item with
    /// nothing after its marker has only hidden characters on it, and TextKit puts their baseline at the line's very bottom, which
    /// would put the marker lower until the first letter is typed. Not private: `-devMarkers` reads it.
    var markerMidY: CGFloat {
        guard let line = textLineFragments.first, let d = decoration else { return firstLine.midY }
        var role = Typography.Role.body
        if case .heading(let level, _, _) = d.kind { role = .heading(level) }
        let baseline = (line.typographicBounds.maxY + d.typography.nsFont(role).descender).rounded()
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

    /// The table this fragment is the first line of, if it is.
    var tableLook: TableLook? {
        guard let d = decoration, case .table(let look, _) = d.kind else { return nil }
        return look
    }

    /// The table, relative to the fragment.
    var tableRect: CGRect? {
        tableLook.map { CGRect(origin: objectOrigin, size: $0.size) }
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

    /// What this fragment shows in the room above its text: a picture, a card, a table or the properties.
    var objectRect: CGRect? { embedRect ?? tableRect ?? propertiesRect }

    /// A foldable heading's chevron, relative to the fragment: in the margin left of the text.
    var chevronRect: CGRect? {
        guard let d = decoration, case .heading = d.kind else { return nil }
        // centred in the gutter: the room between the text view's edge and the text
        let side = d.typography.chevronSide, gutter = EditorNSTextView.textInset + container.padding
        return CGRect(x: leftEdge + container.padding - gutter / 2 - side / 2, y: markerMidY - side / 2, width: side, height: side)
    }

    /// The key of the heading this fragment shows, if it can be folded.
    var foldKey: String? {
        guard let d = decoration, case .heading(_, let key, _) = d.kind else { return nil }
        return key
    }

    override var renderingSurfaceBounds: CGRect {
        let margin = EditorNSTextView.textInset   // the gutter, where the chevron is
        let bounds = super.renderingSurfaceBounds.union(CGRect(x: leftEdge - margin, y: 0, width: container.width + margin, height: layoutFragmentFrame.height))
        return objectRect.map(bounds.union) ?? bounds
    }

    /// The boxes of the inline code in this paragraph, one for each line a span is on, under the text. Where the text is, and so the
    /// box, is read from the layout (the text segments the caret and the selection are made from), not worked out from the glyphs.
    private func drawInlineCode(at point: CGPoint, in context: CGContext) {
        guard let element = textElement as? NSTextParagraph, let layout = textLayoutManager, let elementStart = element.elementRange?.location, element.attributedString.length > 0 else { return }
        let text = element.attributedString
        var spans: [(range: NSRange, look: InlineCodeLook)] = []
        text.enumerateAttribute(InlineCodeLook.key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let look = value as? InlineCodeLook { spans.append((range, look)) }
        }
        guard !spans.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let origin = layoutFragmentFrame.origin
        for (span, look) in spans {
            guard let start = layout.location(elementStart, offsetBy: span.location),
                  let end = layout.location(start, offsetBy: span.length), let range = NSTextRange(location: start, end: end) else { continue }
            layout.enumerateTextSegments(in: range, type: .standard, options: []) { segment, frame, baselineOffset, _ in
                // the room at the span's ends is a gap in the hidden markers beside it, so the box reaches into it only there
                let startsSpan = segment.map { $0.location.compare(start) == .orderedSame } ?? true
                let endsSpan = segment.map { $0.endLocation.compare(end) == .orderedSame } ?? true
                let left = frame.minX - (startsSpan ? look.padding : 0), right = frame.maxX + (endsSpan ? look.padding : 0)
                let baseline = point.y + frame.minY - origin.y + baselineOffset
                look.fill(look.box(from: point.x + left - origin.x, to: point.x + right - origin.x, baseline: baseline))
                return true
            }
        }
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        drawInlineCode(at: point, in: context)
        guard let decoration else { super.draw(at: point, in: context); return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let (padding, width) = container
        let height = layoutFragmentFrame.height
        let line = firstLine
        let left = point.x + leftEdge           // the container's left edge, in the drawing context

        if case .codeBlock(let shape) = decoration.kind { drawBox(shape, left: left, padding: padding, width: width, top: point.y, height: height, in: context) }
        super.draw(at: point, in: context)

        switch decoration.kind {
        case .bullet:
            NSColor.labelColor.setFill()
            let d = decoration.typography.bulletDiameter
            NSBezierPath(ovalIn: CGRect(x: left + padding + decoration.indent + decoration.typography.bulletInset, y: point.y + markerMidY - d / 2, width: d, height: d)).fill()
        case .task(let checked):
            if let rect = checkboxRect {
                if let image = decoration.typography.checkboxImage(checked: checked) {
                    let size = image.size   // the symbol's own proportions, centred in the hit area
                    image.draw(in: CGRect(x: rect.midX - size.width / 2 + point.x, y: rect.midY - size.height / 2 + point.y, width: size.width, height: size.height),
                               from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
        case .embed(let look, let isSelected):
            if let rect = embedRect { look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY), isSelected: isSelected) }
        case .table(let look, let isSelected):
            if let rect = tableRect { look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY), isSelected: isSelected) }
        case .properties(let look):
            if let rect = propertiesRect { look.draw(at: CGPoint(x: point.x + rect.minX, y: point.y + rect.minY)) }
        case .quote(let depth):
            NSColor.controlAccentColor.setFill()
            for level in 0..<depth {
                NSBezierPath(roundedRect: CGRect(x: left + padding + CGFloat(level) * decoration.typography.quoteStep + 2, y: point.y, width: 3, height: height),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
        case .rule:
            NSColor.separatorColor.setFill()
            CGRect(x: left + padding, y: point.y + line.midY - 0.5, width: width - 2 * padding, height: 1).fill()
        case .heading(_, let key, let isFolded):
            // folded: always shown, pointing right; open: only while the pointer is over the heading
            guard isFolded || hover?.key == key, let rect = chevronRect else { break }
            let config = NSImage.SymbolConfiguration(pointSize: decoration.typography.chevronSymbol, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))
            if let image = NSImage(systemSymbolName: isFolded ? "chevron.right" : "chevron.down", accessibilityDescription: isFolded ? "Folded" : "Open")?
                .withSymbolConfiguration(config) {
                let size = image.size   // the symbol's own proportions, centred in the hit area
                image.draw(in: CGRect(x: rect.midX - size.width / 2 + point.x, y: rect.midY - size.height / 2 + point.y, width: size.width, height: size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        case .codeBlock:
            break
        }
    }

    /// This line's part of its code block's box: one rounded rectangle across the block, clipped to the line, so that the corners
    /// are only round where the block starts and ends.
    private func drawBox(_ shape: CodeBlockShape, left: CGFloat, padding: CGFloat, width: CGFloat, top: CGFloat, height: CGFloat, in context: CGContext) {
        guard let radius = decoration?.typography.codeBlockRadius else { return }
        let rows = CGRect(x: left + padding - 4, y: top + shape.gapTop, width: width - 2 * padding + 8, height: height - shape.gapTop - shape.gapBottom)
        // the box is the whole block's; an edge that is not the block's end is left to the line beyond, outside the clip
        var shown = rows
        if !shape.roundsTop { shown.origin.y -= 2 * radius; shown.size.height += 2 * radius }
        if !shape.roundsBottom { shown.size.height += 2 * radius }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rows)
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: shown, xRadius: radius, yRadius: radius).fill()
    }
}
