#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Styling one line of the model: the attributes a line's kind and elements make, and the objects (embedded files, tables, diagrams, properties) that take a line's room.
extension LivePreviewStyler {
    // MARK: Styling one line

    func style(_ index: Int, in storage: NSTextStorage) {
        let line = model.lines[index]
        let whole = NSRange(location: line.range.location, length: min(line.range.length + 1, storage.length - line.range.location))
        guard whole.length > 0 else { return }

        if hiddenLines.contains(index) { collapse(whole, toHeight: 0.01, in: storage); return }   // folded away: no height, nothing drawn
        if let block = model.mermaid(containingLine: index), let look = mermaidLook(of: block) {
            styleMermaid(look, line: index, of: block, whole: whole, in: storage)
            return
        }
        if model.isHiddenFence(index) {   // a code fence: not its text but the padding of the box, which it is the top or the bottom of
            collapse(whole, toHeight: typography.codeBlockPadding + typography.codeBlockMargin, decoration: PreviewDecoration(.codeBlock(codeShape(of: index)), typography: typography), in: storage)
            return
        }

        if let block = model.properties, block.lines.contains(index), columnWidth > 0 {   // as written until the text's width is known
            styleProperties(block, line: index, whole: whole, in: storage)
            return
        }

        if model.objectLines.contains(index), let table = model.table(containingLine: index) {
            styleTable(table, line: index, whole: whole, selected: hasFocus && NSLocationInRange(selection.location, NSRange(location: table.range.location, length: table.range.length + 1)), in: storage)
            return
        }

        if model.objectLines.contains(index), let sole = line.soleEmbed {
            styleEmbed(sole, whole: whole, selected: hasFocus && sole.inline.isTouched(by: selection), in: storage)
            return
        }

        storage.setAttributes([.font: body, .foregroundColor: Palette.label], range: whole)
        let paragraph = NSMutableParagraphStyle()
        var decoration: PreviewDecoration?

        var role = Typography.Role.body
        var lineFont = body
        switch line.kind {
        case .paragraph, .table:   // a table is drawn as a table once the text's width is known; until then it is as written
            break
        case .heading(let level):
            role = .heading(level)
            lineFont = typography.platformFont(role)
            storage.addAttribute(.font, value: lineFont, range: whole)
            hide(line.hiddenPrefix, in: storage)
            if let h = model.heading(atLine: index), h.hasContent {
                decoration = PreviewDecoration(.heading(level: level, key: h.key, isFolded: folded.contains(h.key)), typography: typography)
            }
        case .quote(let depth):
            let indent = CGFloat(depth) * typography.quoteStep
            paragraph.firstLineHeadIndent = indent; paragraph.headIndent = indent
            lineFont = typography.quoteFont(over: body)
            storage.addAttributes([.font: lineFont, .foregroundColor: Palette.secondaryLabel], range: whole)
            hide(line.hiddenPrefix, in: storage)
            decoration = PreviewDecoration(.quote(depth: depth), typography: typography)
        case .bullet, .task:
            let indent = CGFloat(line.indent) * typography.indentStep + typography.listColumn
            paragraph.firstLineHeadIndent = indent; paragraph.headIndent = indent
            hide(line.hiddenPrefix, in: storage)
            if case .task(let checked) = line.kind {
                if checked {   // done: grey and struck through
                    storage.addAttributes([.foregroundColor: Palette.secondaryLabel, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: textRange(of: line, whole))
                }
                decoration = PreviewDecoration(.task(checked: checked), indent: CGFloat(line.indent) * typography.indentStep, typography: typography)
            } else {
                decoration = PreviewDecoration(.bullet, indent: CGFloat(line.indent) * typography.indentStep, typography: typography)
            }
        case .ordered:
            let indent = CGFloat(line.indent) * typography.indentStep
            let number = NSRange(location: line.markerStart, length: line.textStart - line.markerStart)
            let label = storage.attributedSubstring(from: number).string as NSString   // the number and the spaces after it
            func width(_ string: String) -> CGFloat { (string as NSString).size(withAttributes: [.font: body]).width }
            let textOffset = typography.orderedTextOffset(numberWidth: width(label.trimmingCharacters(in: .whitespaces)))
            paragraph.firstLineHeadIndent = indent + typography.numberInset; paragraph.headIndent = indent + textOffset
            hide(line.hiddenPrefix, in: storage)
            storage.addAttribute(.foregroundColor, value: Palette.secondaryLabel, range: number)
            // the text starts at `textOffset` whatever the spaces that end the number are worth: the difference is on the last of them
            // (which is not always there: `1.` with nothing after it)
            if label.length > 1, label.substring(from: label.length - 1) == " " {
                storage.addAttribute(.kern, value: textOffset - typography.numberInset - width(label as String), range: NSRange(location: NSMaxRange(number) - 1, length: 1))
            }
        case .fence, .code:
            role = .codeBlock
            lineFont = typography.platformFont(role)
            storage.addAttributes([.font: lineFont, .foregroundColor: line.kind == .fence ? Palette.secondaryLabel : Palette.label], range: whole)
            paragraph.firstLineHeadIndent = 4; paragraph.headIndent = 4
            decoration = PreviewDecoration(.codeBlock(codeShape(of: index)), typography: typography)
        case .rule:
            hide(line.hiddenPrefix, in: storage)
            decoration = PreviewDecoration(.rule, typography: typography)
        case .frontmatter:
            role = .frontmatter
            lineFont = typography.platformFont(role)
            storage.addAttributes([.font: lineFont, .foregroundColor: Palette.secondaryLabel], range: whole)
        }
        // Every line is the height its role gives it, whatever is in it (code or a hidden marker in a line of text would otherwise
        // change it), and never less than its own font: a line whose characters are all hidden (`- [ ] ` with nothing after it)
        // would otherwise collapse to nothing.
        fixLineHeight(of: paragraph, role: role, font: lineFont)
        // a hidden tab still advances to the next tab stop, whatever its font size: where indentation is made of tabs,
        // tabs stop advancing (the paragraph is indented by its head indent instead)
        if let hidden = line.hiddenPrefix, hidden.length > 0, (storage.string as NSString).substring(with: hidden).contains("\t") {
            paragraph.defaultTabInterval = 0.01
            paragraph.tabStops = []
        }
        storage.addAttribute(.paragraphStyle, value: paragraph, range: whole)
        if let decoration { storage.addAttribute(PreviewDecoration.key, value: decoration, range: whole) }

        for inline in line.inlines { style(inline, of: line, in: storage) }
    }

    /// The room between a line and the next, always carried by the line above (`Typography.room(between:and:)`): a heading's or a table's own below it, and the room
    /// above a heading or a table on the line before it (`LivePreviewModel.spacedBlock`), none under the properties' box, whose own gap is all there is. Carried by the heading itself, the room above it was passed on to what is typed
    /// under it, through the line break's style, and the empty line that ends a note stood that room lower than where it belongs until something was typed.
    func setSpacing(below index: Int, in storage: NSTextStorage) {
        let line = model.lines[index]
        let underProperties = model.properties.map { index + 1 == $0.lines.upperBound + 1 } ?? false      // the properties' box has its own gap, which is all there is
        let lower = index + 1 < model.lines.count && !underProperties ? model.spacedBlock(startingAt: index + 1) : nil
        let spacing = typography.room(between: model.spacedBlock(endingAt: index), and: lower)
        let whole = NSRange(location: line.range.location, length: min(line.range.length + 1, storage.length - line.range.location))
        guard whole.length > 0 else { return }
        var changes: [(NSRange, NSParagraphStyle)] = []
        storage.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            let style = value as? NSParagraphStyle
            guard (style?.paragraphSpacing ?? 0) != spacing else { return }
            let copy = (style?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            copy.paragraphSpacing = spacing
            changes.append((range, copy))
        }
        for (range, style) in changes { storage.addAttribute(.paragraphStyle, value: style, range: range) }
    }

    /// Makes a paragraph's lines as tall as its role gives them (see where a line is styled).
    private func fixLineHeight(of paragraph: NSMutableParagraphStyle, role: Typography.Role, font: PlatformFont) {
        paragraph.minimumLineHeight = typography.fixedLineHeight(role, font: font)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
    }

    /// A plain line of text: the paragraph style of a line with nothing special about it.
    var plainParagraph: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        fixLineHeight(of: paragraph, role: .body, font: body)
        return paragraph
    }

    private func style(_ inline: PreviewInline, of line: PreviewLine, in storage: NSTextStorage) {
        var chip: LinkChipLook?      // the look of the link, when it is drawn as a chip
        func traits(bold: Bool = false, italic: Bool = false) {
            var runs: [(NSRange, PlatformFont)] = []
            storage.enumerateAttribute(.font, in: inline.content) { value, run, _ in runs.append((run, (value as? PlatformFont) ?? body)) }
            for (run, font) in runs { storage.addAttribute(.font, value: font.with(bold: bold, italic: italic), range: run) }
        }
        switch inline.kind {
        case .bold: traits(bold: true)
        case .italic: traits(italic: true)
        case .boldItalic: traits(bold: true, italic: true)
        case .strike: storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: inline.content)
        case .highlight: storage.addAttribute(.backgroundColor, value: Palette.highlight, range: inline.content)
        case .code: storage.addAttributes([.font: typography.platformFont(.code), InlineCodeLook.key: inlineCode], range: inline.content)
        case .wikiLink(let target, let heading):
            if let url = WikiLinkURL.make(target: target, heading: heading) { storage.addAttribute(.link, value: url, range: inline.content); chip = chipLook(.note, for: inline, in: storage) }
        case .link(let href):
            if let url = Self.url(forHref: href) {
                storage.addAttribute(.link, value: url, range: inline.content)
                chip = chipLook(WikiLinkURL.parse(url) == nil ? .site(url) : .note, for: inline, in: storage)
            }
        case .tag:
            // Typing a tag only makes it one when it is ended: with a space, or by moving on. Until then it is plain text.
            let isBeingTyped = selection.length == 0 && selection.location == NSMaxRange(inline.range) && NSMaxRange(inline.range) == NSMaxRange(line.range)
            if !isBeingTyped { storage.addAttribute(.foregroundColor, value: Palette.accent, range: inline.range) }
        case .embed:
            storage.addAttribute(.foregroundColor, value: Palette.link, range: inline.range)   // as written: not the sole thing on its line, or not a file
        }
        guard line.kind != .frontmatter else { return }   // shown as written
        let parts = [inline.leadingMarker, inline.trailingMarker].filter { $0.length > 0 }
        switch inline.markers {
        case .hidden:
            parts.forEach { hide($0, in: storage) }
            // inline code's box has room at each side of its text: the first character of each marker, which is not shown, is as wide as
            // that room (a gap in the text, as kerning, is dropped at the end of a line and half of it is lost in a run of hidden marks)
            if inline.kind == .code {
                for marker in [inline.leadingMarker, inline.trailingMarker] where marker.length > 0 {
                    storage.addAttribute(.font, value: inlineCode.roomFont, range: NSRange(location: marker.location, length: 1))
                }
            }
            if let chip { makeRoom(for: chip, round: inline, in: storage) }
        case .shown: break
        }
    }

    // MARK: Embedded files

    /// A line that is only an embedded file is the file, as an object: the line is as tall as the file's picture, which is drawn
    /// at its top (a paragraph's space before would do as well, but TextKit leaves it out of a note's first line), and its
    /// Markdown never shows. The file is selected, with a ring round it, while the text view has the focus and the caret or a selection is in the line.
    private func styleEmbed(_ sole: (ref: EmbedRef, width: Int?, inline: PreviewInline), whole: NSRange, selected: Bool, in storage: NSTextStorage) {
        guard let embeds, let resolution = embeds.locate(sole.ref) else { return }
        let look = EmbedLook.make(resolution, name: sole.ref.raw, root: embeds.root, askedWidth: sole.width, columnWidth: columnWidth,
                                  displayScale: displayScale, typography: typography) { [weak self] in self?.redraw?() }
        collapse(whole, toHeight: look.size.height + typography.embedGap, decoration: PreviewDecoration(.embed(look, isSelected: selected), typography: typography), in: storage)
    }

    /// A table's line is as tall as the table's row it stands for (the room above and below the table is the lines' own, `setSpacing`) and draws that row's part of the
    /// table; the delimiter line has no row and no height. The table is selected, with a ring round it, while the text view has the focus and the caret or a selection is in it.
    private func styleTable(_ table: TableBlock, line index: Int, whole: NSRange, selected: Bool, in storage: NSTextStorage) {
        let line = index - table.lines.lowerBound
        let (look, editing) = tableLook(of: table)
        let row = line == 0 ? 0 : line - 1      // the line after the header is the delimiter's
        guard line != 1, look.rowHeights.indices.contains(row) else { collapse(whole, toHeight: 0.01, in: storage); return }
        collapse(whole, toHeight: look.rowHeights[row], decoration: PreviewDecoration(.table(look, row: row, isSelected: selected && editing == nil), typography: typography), in: storage)
    }

    /// The table laid out, made once for all its lines while they are styled together (`apply`), and the cell that is being edited in it.
    private func tableLook(of table: TableBlock) -> (look: TableLook, editing: TableLook.Cell?) {
        let editing = activeCell.flatMap { $0.table == table.range.location ? $0.cell : nil }
        if let made = tableLooks[table.range.location] { return (made, editing) }
        let look = TableLook(table.table, width: columnWidth, typography: typography, activeCell: editing)
        tableLooks[table.range.location] = look
        return (look, editing)
    }

    // MARK: Mermaid diagrams

    /// The look of a diagram, if it is to be shown as one: it has been drawn, and the caret is not in its code, which is shown as the
    /// code it is while the person is in it (and until the diagram has been drawn, or if Mermaid cannot read it).
    private func mermaidLook(of block: MermaidBlock) -> MermaidLook? {
        guard columnWidth > 0, !lines(touching: selection).overlaps(block.lines) else { return nil }
        switch MermaidRenderer.shared.state(of: block.source, for: self, whenSettled: { [weak self] in self?.diagramsDrawn?() }) {
        case .ready(let diagram): return MermaidLook(diagram, width: columnWidth, typography: typography)
        case .pending, .failed: return nil
        }
    }

    /// A diagram is drawn from the first line of its code block, which is as tall as the diagram and its margin (`MermaidLook.size`); the lines under it have no height and
    /// show nothing.
    private func styleMermaid(_ look: MermaidLook, line index: Int, of block: MermaidBlock, whole: NSRange, in storage: NSTextStorage) {
        guard index == block.lines.lowerBound else { collapse(whole, toHeight: 0.01, in: storage); return }
        collapse(whole, toHeight: look.size.height, decoration: PreviewDecoration(.mermaid(look), typography: typography), in: storage)
    }

    /// The properties are drawn from the first line of the frontmatter, which is as tall as the box; the lines under it have no height
    /// and show nothing.
    private func styleProperties(_ block: PropertiesBlock, line index: Int, whole: NSRange, in storage: NSTextStorage) {
        guard index == block.lines.lowerBound else { collapse(whole, toHeight: 0.01, in: storage); return }
        let look = PropertiesLook(block.properties, width: columnWidth, typography: typography, editing: activeProperty)
        collapse(whole, toHeight: look.size.height + PropertiesLook.gap, decoration: PreviewDecoration(.properties(look), typography: typography), in: storage)
    }

    // MARK: Helpers

    /// A line with no text showing, as tall as `height`.
    private func collapse(_ range: NSRange, toHeight height: CGFloat, decoration: PreviewDecoration? = nil, in storage: NSTextStorage) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = height; paragraph.maximumLineHeight = height
        storage.setAttributes([.font: hiddenFont, .foregroundColor: PlatformColor.clear, .paragraphStyle: paragraph], range: range)
        if let decoration { storage.addAttribute(PreviewDecoration.key, value: decoration, range: range) }
    }

    /// Where line `index` is in its code block's box. With the fences hidden, their lines are the box's padding and its margin.
    private func codeShape(of index: Int) -> CodeBlockShape {
        guard let block = model.codeBlock(containing: index) else { return CodeBlockShape() }
        var shape = CodeBlockShape(roundsTop: index == block.opener, roundsBottom: index == block.last)
        if block.hidesFences {
            if index == block.opener { shape.gapTop = typography.codeBlockMargin }
            if index == block.last { shape.gapBottom = typography.codeBlockMargin }
        }
        shape.holdsCopy = block.holdsCopy(atLine: index)
        return shape
    }

    /// The look of `inline` as a chip, which its text is given: nil where links are not chips.
    private func chipLook(_ destination: LinkChipLook.Destination, for inline: PreviewInline, in storage: NSTextStorage) -> LinkChipLook? {
        guard showsLinkChips, inline.content.length > 0, inline.content.location < storage.length else { return nil }
        let font = storage.attribute(.font, at: inline.content.location, effectiveRange: nil) as? PlatformFont ?? body
        let look = LinkChipLook(destination, metrics: linkChipMetrics(for: font), isCut: inline.elision != nil)
        storage.addAttribute(LinkChipLook.key, value: look, range: inline.content)      // the text's colour is the view's for links (`LinkChipLook.linkAppearance`)
        return look
    }

    /// The room a chip has at each side of its text: the first character of each hidden marker is as wide as the room (a gap in the text, as kerning, is dropped at the end of a line and not placed alike by TextKit).
    private func makeRoom(for chip: LinkChipLook, round inline: PreviewInline, in storage: NSTextStorage) {
        if inline.leadingMarker.length > 0 { storage.addAttribute(.font, value: chip.metrics.leadingRoomFont, range: NSRange(location: inline.leadingMarker.location, length: 1)) }
        // a name that is cut shows no more after its first characters, and the room after them has the ellipsis's room in it too
        if let cut = inline.elision { hide(cut, in: storage) }
        if inline.trailingMarker.length > 0 {
            storage.addAttribute(.font, value: chip.isCut ? chip.metrics.cutTrailingRoomFont : chip.metrics.trailingRoomFont, range: NSRange(location: inline.trailingMarker.location, length: 1))
        }
    }

    private func hide(_ range: NSRange?, in storage: NSTextStorage) {
        guard let range, range.length > 0 else { return }
        storage.addAttributes([.font: hiddenFont, .foregroundColor: PlatformColor.clear], range: range)
    }

    private func textRange(of line: PreviewLine, _ whole: NSRange) -> NSRange {
        NSRange(location: line.textStart, length: max(NSMaxRange(whole) - line.textStart, 0))
    }

    /// Web and mail links open as they are. Anything else is a path to a note or file in the workspace, followed like a wiki link.
    static func url(forHref href: String) -> URL? {
        if let target = MarkdownLink.workspaceTarget(href) { return WikiLinkURL.make(target: target.target, heading: target.heading) }
        return URL(string: href)
    }
}
