import AppKit

/// Turns `LivePreviewModel` into what the text view shows. Everything is attributes on the unchanged source text:
/// markers that are not being edited get a zero-size font and a clear color, and block structure (indents, bullets,
/// checkboxes, quote bars, code backgrounds) comes from paragraph styles plus `PreviewDecoration`, which
/// `PreviewFragment` draws. The characters themselves are never touched, so copy, find, undo and saving all see the
/// exact Markdown.
@MainActor final class LivePreviewStyler {
    private(set) var model = LivePreviewModel.parse("")

    private let body = NSFont.preferredFont(forTextStyle: .body)
    private lazy var mono = NSFont.monospacedSystemFont(ofSize: body.pointSize - 1, weight: .regular)
    private lazy var small = NSFont.monospacedSystemFont(ofSize: body.pointSize - 2, weight: .regular)
    private let hiddenFont = NSFont.systemFont(ofSize: 0.01)
    private let headingStyles: [NSFont.TextStyle] = [.title1, .title2, .title3, .headline, .headline, .headline]
    private var headingFonts: [Int: NSFont] = [:]

    static let columnWidth: CGFloat = 7           // one column of indentation, in points
    static let listColumn: CGFloat = 18           // the room a bullet or checkbox takes before the text
    static let quoteStep: CGFloat = 14

    // MARK: Entry points

    /// What the caret was last styled for: lines the selection touches show their markers.
    private var selection = NSRange(location: 0, length: 0)

    /// Parses and styles all of `storage`: a note was loaded.
    func restyleAll(_ storage: NSTextStorage, selection: NSRange) {
        self.selection = selection
        model = LivePreviewModel.parse(storage.string)
        apply(to: Set(model.lines.indices), in: storage)
    }

    /// The text was edited, in `edited` (its range in the new text; nil if that is not known, which styles everything).
    /// Parses again and styles only the lines that are not the same as before, the ones that were typed in (characters
    /// typed next to a hidden marker would otherwise keep its zero-size font), and the ones whose markers show or hide
    /// because the caret is, or was, on them.
    func textChanged(_ storage: NSTextStorage, selection new: NSRange, edited: NSRange?) {
        let old = model, oldSelection = selection
        model = LivePreviewModel.parse(storage.string)
        selection = new
        guard let edited else { apply(to: Set(model.lines.indices), in: storage); return }
        let (head, tail) = old.unchangedLines(comparedWith: model)
        var dirty = Set(head..<(model.lines.count - tail))
        dirty.formUnion(lines(touching: edited))
        dirty.formUnion(lines(touching: new))
        // where the caret was, as lines of the new text: lines before the change are unmoved, lines after it have shifted
        for i in old.lineIndexes(touching: clamped(oldSelection, to: old)) {
            if i < head { dirty.insert(i) } else if i >= old.lines.count - tail { dirty.insert(i + model.lines.count - old.lines.count) }
        }
        apply(to: dirty, in: storage)
    }

    /// The caret moved: the lines it left and the lines it reached change which markers show.
    func selectionChanged(_ storage: NSTextStorage, to new: NSRange) {
        let old = selection
        selection = new
        apply(to: Set(lines(touching: old)).union(lines(touching: new)), in: storage)
    }

    private func lines(touching range: NSRange) -> ClosedRange<Int> {
        model.lineIndexes(touching: clamped(range, to: model))
    }

    private func clamped(_ range: NSRange, to model: LivePreviewModel) -> NSRange {
        let end = model.lines.last.map { NSMaxRange($0.range) } ?? 0
        let location = min(range.location, end)
        return NSRange(location: location, length: min(range.length, end - location))
    }

    private func apply(to lineIndexes: Set<Int>, in storage: NSTextStorage) {
        guard storage.length > 0 else { return }
        storage.beginEditing()
        for i in lineIndexes.sorted() where i < model.lines.count { style(i, in: storage) }
        storage.endEditing()
    }

    /// What typing at `caret` should look like: the surrounding text's own style, never the zero-size one of a hidden marker.
    func typingAttributes(in storage: NSTextStorage, caret: Int) -> [NSAttributedString.Key: Any] {
        func attrs(at i: Int) -> [NSAttributedString.Key: Any]? {
            guard i >= 0, i < storage.length else { return nil }
            let a = storage.attributes(at: i, effectiveRange: nil)
            return (a[.font] as? NSFont).map { $0.pointSize > 1 } == true ? a : nil
        }
        var a = attrs(at: caret) ?? attrs(at: caret - 1) ?? [.font: body, .foregroundColor: NSColor.labelColor]
        a[.link] = nil; a[.backgroundColor] = nil; a[PreviewDecoration.key] = nil
        return a
    }

    // MARK: Styling one line

    private func style(_ index: Int, in storage: NSTextStorage) {
        let line = model.lines[index]
        let whole = NSRange(location: line.range.location, length: min(line.range.length + 1, storage.length - line.range.location))
        guard whole.length > 0 else { return }
        let revealed = line.isRevealed(by: selection)

        storage.setAttributes([.font: body, .foregroundColor: NSColor.labelColor], range: whole)
        let paragraph = NSMutableParagraphStyle()
        var decoration: PreviewDecoration?

        var lineFont = body
        switch line.kind {
        case .paragraph:
            break
        case .heading(let level):
            lineFont = headingFont(level)
            storage.addAttribute(.font, value: lineFont, range: whole)
            paragraph.paragraphSpacingBefore = level <= 2 ? 10 : 6
            marker(line.marker, revealed: revealed, in: storage)
        case .quote(let depth):
            let indent = CGFloat(depth) * Self.quoteStep
            paragraph.firstLineHeadIndent = indent; paragraph.headIndent = indent
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: whole)
            marker(line.marker, revealed: revealed, in: storage)
            decoration = PreviewDecoration(.quote(depth: depth))
        case .bullet, .task:
            let indent = CGFloat(line.indent) * Self.columnWidth + Self.listColumn
            paragraph.firstLineHeadIndent = indent; paragraph.headIndent = indent
            hide(line.hiddenPrefix, in: storage)
            if case .task(let checked) = line.kind {
                if checked { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: textRange(of: line, whole)) }
                decoration = PreviewDecoration(.task(checked: checked), indent: CGFloat(line.indent) * Self.columnWidth)
            } else {
                decoration = PreviewDecoration(.bullet, indent: CGFloat(line.indent) * Self.columnWidth)
            }
        case .ordered:
            let indent = CGFloat(line.indent) * Self.columnWidth
            let number = NSRange(location: line.markerStart, length: line.textStart - line.markerStart)
            let width = (storage.attributedSubstring(from: number).string as NSString).size(withAttributes: [.font: body]).width
            paragraph.firstLineHeadIndent = indent; paragraph.headIndent = indent + width
            hide(line.hiddenPrefix, in: storage)
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: number)
        case .fence, .code:
            lineFont = mono
            storage.addAttributes([.font: mono, .foregroundColor: line.kind == .fence ? NSColor.secondaryLabelColor : NSColor.labelColor], range: whole)
            paragraph.firstLineHeadIndent = 4; paragraph.headIndent = 4
            decoration = PreviewDecoration(.codeBlock)
        case .rule:
            if revealed { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: whole) }
            else { hide(line.range, in: storage); decoration = PreviewDecoration(.rule) }
            paragraph.minimumLineHeight = body.pointSize * 1.6
        case .frontmatter:
            lineFont = small
            storage.addAttributes([.font: small, .foregroundColor: NSColor.secondaryLabelColor], range: whole)
        }
        // a line whose characters are all hidden (`- [ ] ` with nothing after it) would otherwise collapse to nothing
        paragraph.minimumLineHeight = max(paragraph.minimumLineHeight, (lineFont.ascender - lineFont.descender + lineFont.leading).rounded(.up))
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

    private func style(_ inline: PreviewInline, of line: PreviewLine, in storage: NSTextStorage) {
        let hides = line.kind != .frontmatter && inline.kind != .embed
        let revealed = inline.isRevealed(by: selection)
        func traits(_ mask: NSFontTraitMask) {
            var runs: [(NSRange, NSFont)] = []
            storage.enumerateAttribute(.font, in: inline.content) { value, run, _ in runs.append((run, (value as? NSFont) ?? body)) }
            for (run, font) in runs { storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: mask), range: run) }
        }
        switch inline.kind {
        case .bold: traits(.boldFontMask)
        case .italic: traits(.italicFontMask)
        case .boldItalic: traits(.boldFontMask); traits(.italicFontMask)
        case .strike: storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: inline.content)
        case .highlight: storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), range: inline.content)
        case .code: storage.addAttributes([.font: mono, .backgroundColor: NSColor.quaternaryLabelColor], range: inline.content)
        case .wikiLink(let target, let heading):
            if let url = WikiLinkURL.make(target: target, heading: heading) { storage.addAttribute(.link, value: url, range: inline.content) }
        case .link(let href):
            if let url = Self.url(forHref: href) { storage.addAttribute(.link, value: url, range: inline.content) }
        case .embed:
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: inline.range)   // shown in the inspector
        }
        guard hides else { return }
        for part in [inline.leadingMarker, inline.trailingMarker] where part.length > 0 { marker(part, revealed: revealed, in: storage) }
    }

    // MARK: Helpers

    /// Shows a marker as dimmed source while its element is being edited, and hides it otherwise.
    private func marker(_ range: NSRange, revealed: Bool, in storage: NSTextStorage) {
        if revealed { storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: range) } else { hide(range, in: storage) }
    }

    private func hide(_ range: NSRange?, in storage: NSTextStorage) {
        guard let range, range.length > 0 else { return }
        storage.addAttributes([.font: hiddenFont, .foregroundColor: NSColor.clear], range: range)
    }

    private func textRange(of line: PreviewLine, _ whole: NSRange) -> NSRange {
        NSRange(location: line.textStart, length: max(NSMaxRange(whole) - line.textStart, 0))
    }

    private func headingFont(_ level: Int) -> NSFont {
        if let f = headingFonts[level] { return f }
        let f = NSFontManager.shared.convert(NSFont.preferredFont(forTextStyle: headingStyles[min(max(level, 1), 6) - 1]), toHaveTrait: .boldFontMask)
        headingFonts[level] = f
        return f
    }

    /// Web and mail links open as they are. Anything else is a path to a note or file in the vault, followed like a wiki link.
    static func url(forHref href: String) -> URL? {
        if let target = MarkdownLink.vaultTarget(href) { return WikiLinkURL.make(target: target.target, heading: target.heading) }
        return URL(string: href)
    }
}
