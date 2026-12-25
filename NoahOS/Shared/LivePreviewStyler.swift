#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Turns `LivePreviewModel` into what the text view shows. Everything is attributes on the unchanged source text:
/// Markdown markers get a zero-size font and a clear color (the one exception is a link's address, which shows while the
/// caret is in the link, since it can only be edited as text), and block structure (indents, bullets,
/// checkboxes, quote bars, code backgrounds) comes from paragraph styles plus `PreviewDecoration`, which
/// `PreviewFragment` draws. The characters themselves are never touched, so copy, find, undo and saving all see the
/// exact Markdown.
@MainActor final class LivePreviewStyler {
    private(set) var model = LivePreviewModel.parse("")

    /// The headings folded away (`FoldableHeading.key`): their sections are laid out at no height.
    private(set) var folded: Set<String> = []
    /// Lines of `model` that are folded away.
    private var hiddenLines: Set<Int> = []
    /// Called when editing a folded heading's text changed its key, with the folds as they are now.
    var foldsDidChange: ((Set<String>) -> Void)?

    /// The type scale the note is styled in. Setting a new one changes the fonts, but not the text: style the note again after.
    var typography: Typography { didSet { if typography != oldValue { body = typography.platformFont(.body); inlineCode = InlineCodeLook(typography) } } }
    private var body: PlatformFont
    /// How inline code looks in this type scale.
    private(set) var inlineCode: InlineCodeLook
    private let hiddenFont = PlatformFont.systemFont(ofSize: 0.01)

    /// Whether the text is a table's cell: only its inline elements are Markdown (see `LivePreviewModel.parse(cell:)`).
    var isCell = false

    /// The width of the text that tables and the properties box are drawn to fit (0 until it is laid out: they are shown as written
    /// until then).
    var columnWidth: CGFloat = 0

    /// The cell of a table that is being edited (the offset of the table's first character and the cell): it is drawn tinted.
    private(set) var activeCell: (table: Int, cell: TableLook.Cell)?
    /// The property whose value is being edited: its value is not drawn, the text view over it shows it.
    private(set) var activeProperty: Int?

    /// Where the note's embedded files are. Without them (and `columnWidth`), an embed is shown as written. `redraw` is called when a
    /// picture has been decoded.
    var embeds: EmbedSource?
    var redraw: (() -> Void)?
    /// Called when a diagram has been drawn (or found unreadable): the note's objects are made again, so that it shows.
    var diagramsDrawn: (() -> Void)?
    /// Pixels to the point of the display the note is on: how fine a picture is decoded.
    var displayScale: CGFloat = 2

    init(typography: Typography = Typography()) { self.typography = typography; body = typography.platformFont(.body); inlineCode = InlineCodeLook(typography) }

    // MARK: Entry points

    /// What the caret was last styled for: links the selection touches show their markers.
    private var selection = NSRange(location: 0, length: 0)
    /// Whether the text view has the focus. A picture or a table is selected, with its ring, only while it has: a note that has just been opened has its caret at the
    /// start, which is no choice of the person's, and a picture on its first line is not selected by it.
    private(set) var hasFocus = false

    /// Parses and styles all of `storage`: a note was loaded.
    func restyleAll(_ storage: NSTextStorage, selection: NSRange, folded: Set<String>? = nil) {
        self.selection = selection
        if let folded { self.folded = folded }
        model = parsed(storage.string)
        hiddenLines = model.hiddenLines(folded: self.folded)
        apply(to: Set(model.lines.indices), in: storage)
    }

    /// The text was edited, in `edited` (its range in the new text; nil if that is not known, which styles everything).
    /// Parses again and styles only the lines that are not the same as before, the ones that were typed in (characters
    /// typed next to a hidden marker would otherwise keep its zero-size font), and the ones whose markers show or hide
    /// because the caret is, or was, in a link on them.
    func textChanged(_ storage: NSTextStorage, selection new: NSRange, edited: NSRange?) {
        let old = model, oldSelection = selection, oldHidden = hiddenLines, oldFolded = folded
        model = parsed(storage.string, afterEditing: edited)
        selection = new
        let (head, tail) = old.unchangedLines(comparedWith: model)
        // a line of the old text, as a line of the new text (nil: it was edited, or the edit changed the number of lines around it)
        let delta = model.lines.count - old.lines.count
        func newIndex(_ i: Int) -> Int? { i < head ? i : (i >= old.lines.count - tail ? i + delta : (delta == 0 ? i : nil)) }
        followRenamedFolds(from: old, newIndex: newIndex)
        hiddenLines = model.hiddenLines(folded: folded)
        guard let edited else { apply(to: Set(model.lines.indices), in: storage); return }
        var dirty = Set(head..<(model.lines.count - tail))
        // lines that were folded away or brought back, headings that gained or lost their chevron, and code blocks whose box changed
        let oldLooks = blockLooks(of: old, hidden: oldHidden, folded: oldFolded), newLooks = blockLooks(of: model, hidden: hiddenLines, folded: folded)
        for i in model.lines.indices {
            guard let o = (i < head ? i : (i >= model.lines.count - tail ? i - delta : nil)) else { continue }
            if oldLooks[o] != newLooks[i] { dirty.insert(i) }
        }
        // the properties are drawn from the first line, which is not edited when a property is added or taken out below it
        if old.properties != model.properties, let block = model.properties { dirty.insert(block.lines.lowerBound) }
        dirty.formUnion(lines(touching: edited))
        dirty.formUnion(lines(touching: new))
        // where the caret was, as lines of the new text: lines before the change are unmoved, lines after it have shifted
        for i in old.lineIndexes(touching: clamped(oldSelection, to: old)) {
            if i < head { dirty.insert(i) } else if i >= old.lines.count - tail { dirty.insert(i + model.lines.count - old.lines.count) }
        }
        apply(to: dirty, in: storage)
    }

    /// What a line shows of the folds. Lines with equal looks need no styling again.
    private enum BlockLook: Equatable {
        case folded                                                     // folded away
        case heading(key: String, canFold: Bool, isFolded: Bool)        // its chevron
        case code(opens: Bool, closes: Bool, hidesFences: Bool)         // its place in a code block's box
    }

    private func blockLooks(of model: LivePreviewModel, hidden: Set<Int>, folded: Set<String>) -> [Int: BlockLook] {
        var looks = Dictionary(uniqueKeysWithValues: hidden.map { ($0, BlockLook.folded) })
        for h in model.headings { looks[h.line] = .heading(key: h.key, canFold: h.hasContent, isFolded: folded.contains(h.key)) }
        for b in model.codeBlocks {
            for i in b.opener...b.last where looks[i] == nil { looks[i] = .code(opens: i == b.opener, closes: i == b.last, hidesFences: b.hidesFences) }
        }
        return looks
    }

    /// A folded heading whose text was edited has a new key: the fold goes with it, so what is under it stays folded.
    private func followRenamedFolds(from old: LivePreviewModel, newIndex: (Int) -> Int?) {
        guard !folded.isEmpty else { return }
        let keys = Set(model.headings.map(\.key))
        var next = folded
        for h in old.headings where folded.contains(h.key) && !keys.contains(h.key) {
            guard let i = newIndex(h.line), let now = model.heading(atLine: i), now.level == h.level, !next.contains(now.key) else { continue }
            next.remove(h.key); next.insert(now.key)
        }
        if next != folded { folded = next; foldsDidChange?(next) }
    }

    /// The folds changed (the person folded or unfolded a heading, or the note's saved folds arrived): styles what that changes.
    func setFolded(_ new: Set<String>, in storage: NSTextStorage) {
        let oldHidden = hiddenLines, old = folded
        folded = new
        hiddenLines = model.hiddenLines(folded: new)
        var dirty = oldHidden.symmetricDifference(hiddenLines)
        for h in model.headings where old.contains(h.key) != new.contains(h.key) { dirty.insert(h.line) }
        apply(to: dirty, in: storage)
    }

    /// The folds as they would be with heading `key` folded if it is open, or opened if it is folded.
    func foldsToggling(_ key: String) -> Set<String> {
        var next = folded
        if next.remove(key) == nil { next.insert(key) }
        return next
    }

    /// Folds exactly these headings (keys of headings that are gone are dropped), and returns what is folded now.
    @discardableResult
    func setFolds(_ folds: Set<String>, in storage: NSTextStorage) -> Set<String> {
        let kept = model.foldKeys(in: folds)
        setFolded(kept, in: storage)
        return kept
    }

    /// Where a caret that is in what is folded away goes instead: the end of the folded heading. Nil if it is in sight.
    func caretOutOfFold(_ caret: Int) -> Int? {
        fold(hidingOffset: caret).map { NSMaxRange(model.lines[$0.line].range) }
    }

    /// Styles the headings named by `keys` again, to draw them anew.
    func restyleHeadings(_ keys: [String], in storage: NSTextStorage) {
        apply(to: Set(model.headings.filter { keys.contains($0.key) }.map(\.line)), in: storage)
    }

    /// The fold that has line `offset` out of sight, if any.
    func fold(hidingOffset offset: Int) -> FoldableHeading? {
        guard !hiddenLines.isEmpty else { return nil }
        let line = model.lineIndex(at: offset)
        return hiddenLines.contains(line) ? model.fold(hiding: line, folded: folded) : nil
    }

    /// Where an arrow key that would put the caret on a line that is folded away puts it instead: on the next line in sight
    /// when going on, and at the end of the folded heading when going back.
    func caretOutOfFold(_ caret: Int, from old: Int) -> Int {
        guard let fold = fold(hidingOffset: caret) else { return caret }
        let heading = model.lines[fold.line]
        guard caret > old, fold.section.upperBound < model.lines.count else { return NSMaxRange(heading.range) }
        return model.restingCaret(model.lines[fold.section.upperBound].range.location, from: caret)
    }

    /// The embedded pictures and cards, the tables and the properties are made again: the text's width changed, or the files in the
    /// vault did.
    func restyleObjects(in storage: NSTextStorage) {
        var dirty = model.objectLines
        model.objectLines = objectLines(of: model)
        dirty.formUnion(model.objectLines)
        for block in model.mermaid { dirty.formUnion(block.lines) }
        if let block = model.properties { dirty.formUnion(block.lines) }
        apply(to: dirty, in: storage)
    }

    /// A cell is being edited, or no longer is: its table is drawn again.
    func setActiveCell(_ new: (table: Int, cell: TableLook.Cell)?, in storage: NSTextStorage) {
        let old = activeCell
        activeCell = new
        let starts = Set([old?.table, new?.table].compactMap { $0 })
        apply(to: Set(model.tables.filter { starts.contains($0.range.location) }.map(\.lines.lowerBound)), in: storage)
    }

    /// A property is being edited, or no longer is: the properties are drawn again.
    func setActiveProperty(_ new: Int?, in storage: NSTextStorage) {
        guard new != activeProperty else { return }
        activeProperty = new
        if let block = model.properties { apply(to: Set(block.lines), in: storage) }
    }

    /// The model of `text`. After an edit (`edited`: what it wrote, in `text`) of the text the model describes, only what the edit changed is read again.
    private func parsed(_ text: String, afterEditing edited: NSRange? = nil) -> LivePreviewModel {
        var model: LivePreviewModel
        if isCell { model = LivePreviewModel.parse(cell: text) }
        else if let edited {
            model = self.model.reparsed(text, edited: edited)
            #if DEBUG
            // `-devVerifyParse`: what the text view says an edit wrote is what makes the parse after it the parse of the whole text (the scenarios and the keys typed are the check)
            if CommandLine.arguments.contains("-devVerifyParse"), model != LivePreviewModel.parse(text) {
                FileHandle.standardError.write(Data("PARSE MISMATCH after an edit at \(edited): the text is \(text.utf16.count) long\n".utf8))
            }
            #endif
        } else { model = LivePreviewModel.parse(text) }
        model.objectLines = objectLines(of: model)
        return model
    }

    /// The lines that are shown as an object: a table, or only an embed of a file the vault has or should have (not a note).
    private func objectLines(of model: LivePreviewModel) -> Set<Int> {
        guard columnWidth > 0 else { return [] }
        var lines = Set(model.tables.flatMap { Array($0.lines) })
        if let embeds { lines.formUnion(model.lines.indices.filter { i in model.lines[i].soleEmbed.map { embeds.locate($0.ref) != nil } ?? false }) }
        return lines
    }

    /// The caret moved: a link it left hides its address and a link it reached shows it.
    func selectionChanged(_ storage: NSTextStorage, to new: NSRange) {
        let old = selection
        selection = new
        apply(to: Set(lines(touching: old)).union(lines(touching: new)), in: storage)
    }

    /// The text view gained or lost the focus: the object the caret is on is selected, or not. Without a `storage` (the text is being edited, and styled once that
    /// is done) it is only noted.
    func focusChanged(to focused: Bool, restyling storage: NSTextStorage?) {
        guard focused != hasFocus else { return }
        hasFocus = focused
        if let storage { apply(to: Set(lines(touching: selection)), in: storage) }
    }

    private func lines(touching range: NSRange) -> ClosedRange<Int> {
        model.lineIndexes(touching: clamped(range, to: model))
    }

    private func clamped(_ range: NSRange, to model: LivePreviewModel) -> NSRange {
        let end = model.lines.last.map { NSMaxRange($0.range) } ?? 0
        let location = min(range.location, end)
        return NSRange(location: location, length: min(range.length, end - location))
    }

    /// The tables laid out for the lines being styled, by the offset of the table's first character.
    private var tableLooks: [Int: TableLook] = [:]

    private func apply(to lineIndexes: Set<Int>, in storage: NSTextStorage) {
        guard storage.length > 0 else { return }
        defer { tableLooks = [:] }      // they are for the lines styled together here, not for the next time
        storage.beginEditing()
        // a table, or a diagram, is drawn from its first line, whatever line of it changed
        var all = lineIndexes
        for i in lineIndexes {
            if let table = model.table(containingLine: i) { all.formUnion(table.lines) }
            if let diagram = model.mermaid(containingLine: i) { all.formUnion(diagram.lines) }
        }
        for i in all.sorted() where i < model.lines.count { style(i, in: storage) }
        // the room between lines is set on the line above (the line before each one styled too: what comes next to it may have changed)
        for i in all.union(all.map { $0 - 1 }).sorted() where i >= 0 && i < model.lines.count { setSpacing(below: i, in: storage) }
        storage.endEditing()
    }

    /// The last paragraph of the text as TextKit should lay it out, if that is not how it is stored (else nil). A note that ends
    /// with a line break has an empty last line, which has no text of its own: TextKit lays it out from the last character, the line
    /// break, which belongs to the line above and so carries its paragraph (a picture's height, a list's indent), except when the
    /// caret is on it, when it is laid out from what is typed there. Left so, the line looks different, and moves, according to where the
    /// caret is. So the line break is given a plain paragraph in the copy TextKit lays out, which is the empty line's; the stored text
    /// cannot have it (a paragraph's style is made the same throughout), and the line above is laid out from its first character.
    func paragraphForLayout(_ range: NSRange, of text: NSTextStorage) -> NSAttributedString? {
        guard range.length > 1, NSMaxRange(range) == text.length, (text.string as NSString).character(at: text.length - 1) == 0x0A else { return nil }
        let paragraph = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        paragraph.addAttribute(.paragraphStyle, value: plainParagraph, range: NSRange(location: paragraph.length - 1, length: 1))
        return paragraph
    }

    /// Whether `caret` is on the empty line a note that ends with a line break has at its end.
    func isOnEmptyLastLine(_ caret: Int, in storage: NSTextStorage) -> Bool {
        caret == storage.length && caret > 0 && (storage.string as NSString).character(at: caret - 1) == 0x0A
    }

    /// What typing at `caret` should look like: the surrounding text's own style, never the zero-size one of a hidden marker.
    /// On the empty line that ends the note there is no text to take it from, and the line break before it belongs to the line
    /// above (a heading's size), so it is a plain body line.
    func typingAttributes(in storage: NSTextStorage, caret: Int) -> [NSAttributedString.Key: Any] {
        let plain: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: Palette.label, .paragraphStyle: plainParagraph]
        if isOnEmptyLastLine(caret, in: storage) { return plain }
        func attrs(at i: Int) -> [NSAttributedString.Key: Any]? {
            guard i >= 0, i < storage.length else { return nil }
            let a = storage.attributes(at: i, effectiveRange: nil)
            let shown = (a[.font] as? PlatformFont).map { $0.pointSize > 1 } == true && (a[.foregroundColor] as? PlatformColor)?.alpha != 0   // not a hidden marker
            return shown ? a : nil
        }
        var a = attrs(at: caret) ?? attrs(at: caret - 1) ?? plain
        a[.link] = nil; a[.backgroundColor] = nil; a[.kern] = nil; a[PreviewDecoration.key] = nil; a[InlineCodeLook.key] = nil
        return a
    }

    // MARK: Styling one line

    private func style(_ index: Int, in storage: NSTextStorage) {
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
            storage.addAttribute(.foregroundColor, value: Palette.secondaryLabel, range: whole)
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
            role = .code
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

    /// The room between a line and the next, always carried by the line above (`Typography.gap`): a heading's own below it, and the room above a heading on the
    /// line before it, none under the properties' box, whose own gap is all there is. Carried by the heading itself, the room above it was passed on to what is typed
    /// under it, through the line break's style, and the empty line that ends a note stood that room lower than where it belongs until something was typed.
    private func setSpacing(below index: Int, in storage: NSTextStorage) {
        let line = model.lines[index]
        var spacing: CGFloat = 0
        if case .heading(let level) = line.kind { spacing += typography.spaceAfter(heading: level) }
        if index + 1 < model.lines.count, case .heading(let next) = model.lines[index + 1].kind,
           !(model.properties.map { index + 1 == $0.lines.upperBound + 1 } ?? false) {
            spacing += typography.spaceBefore(heading: next)
        }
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
        let fontHeight = (font.ascender - font.descender + font.leading).rounded(.up)
        paragraph.minimumLineHeight = max(typography.lineHeight(role), fontHeight)
        paragraph.maximumLineHeight = paragraph.minimumLineHeight
    }

    /// A plain line of text: the paragraph style of a line with nothing special about it.
    private var plainParagraph: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        fixLineHeight(of: paragraph, role: .body, font: body)
        return paragraph
    }

    private func style(_ inline: PreviewInline, of line: PreviewLine, in storage: NSTextStorage) {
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
            if let url = WikiLinkURL.make(target: target, heading: heading) { storage.addAttribute(.link, value: url, range: inline.content) }
        case .link(let href):
            if let url = Self.url(forHref: href) { storage.addAttribute(.link, value: url, range: inline.content) }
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
        case .revealedByCaret:
            // a link's address can only be edited as text, so it shows while the caret is in the link
            if inline.isTouched(by: selection) { parts.forEach { storage.addAttribute(.foregroundColor, value: Palette.tertiaryLabel, range: $0) } }
            else { parts.forEach { hide($0, in: storage) } }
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

    /// A table's line is as tall as the table's row it stands for (the last has the gap below the table as well) and draws that row's part of the
    /// table; the delimiter line has no row and no height. The table is selected, with a ring round it, while the text view has the focus and the caret or a selection is in it.
    private func styleTable(_ table: TableBlock, line index: Int, whole: NSRange, selected: Bool, in storage: NSTextStorage) {
        let line = index - table.lines.lowerBound
        let (look, editing) = tableLook(of: table)
        let row = line == 0 ? 0 : line - 1      // the line after the header is the delimiter's
        guard line != 1, look.rowHeights.indices.contains(row) else { collapse(whole, toHeight: 0.01, in: storage); return }
        let gap = row == look.rowHeights.count - 1 ? typography.tableGap : 0
        collapse(whole, toHeight: look.rowHeights[row] + gap, decoration: PreviewDecoration(.table(look, row: row, isSelected: selected && editing == nil), typography: typography), in: storage)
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

    /// A diagram is drawn from the first line of its code block, which is as tall as the diagram; the lines under it have no height and
    /// show nothing.
    private func styleMermaid(_ look: MermaidLook, line index: Int, of block: MermaidBlock, whole: NSRange, in storage: NSTextStorage) {
        guard index == block.lines.lowerBound else { collapse(whole, toHeight: 0.01, in: storage); return }
        collapse(whole, toHeight: look.size.height + typography.embedGap, decoration: PreviewDecoration(.mermaid(look), typography: typography), in: storage)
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
        return shape
    }

    private func hide(_ range: NSRange?, in storage: NSTextStorage) {
        guard let range, range.length > 0 else { return }
        storage.addAttributes([.font: hiddenFont, .foregroundColor: PlatformColor.clear], range: range)
    }

    private func textRange(of line: PreviewLine, _ whole: NSRange) -> NSRange {
        NSRange(location: line.textStart, length: max(NSMaxRange(whole) - line.textStart, 0))
    }

    /// Web and mail links open as they are. Anything else is a path to a note or file in the vault, followed like a wiki link.
    static func url(forHref href: String) -> URL? {
        if let target = MarkdownLink.vaultTarget(href) { return WikiLinkURL.make(target: target.target, heading: target.heading) }
        return URL(string: href)
    }
}
