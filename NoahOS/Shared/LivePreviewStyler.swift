#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Turns `LivePreviewModel` into what the text view shows. Everything is attributes on the unchanged source text:
/// Markdown markers get a zero-size font and a clear color (a link's too: it is edited in a sheet, `Formatting.LinkSheet`), and block structure (indents, bullets,
/// checkboxes, quote bars, code backgrounds) comes from paragraph styles plus `PreviewDecoration`, which
/// `PreviewFragment` draws. The characters themselves are never touched, so copy, find, undo and saving all see the
/// exact Markdown.
@MainActor final class LivePreviewStyler {
    private(set) var model = LivePreviewModel.parse("")

    /// The headings folded away (`FoldableHeading.key`): their sections are laid out at no height.
    private(set) var folded: Set<String> = []
    /// Lines of `model` that are folded away.
    private(set) var hiddenLines: Set<Int> = []
    /// Called when editing a folded heading's text changed its key, with the folds as they are now.
    var foldsDidChange: ((Set<String>) -> Void)?

    /// The type scale the note is styled in. Setting a new one changes the fonts, but not the text: style the note again after.
    var typography: Typography { didSet { if typography != oldValue { body = typography.platformFont(.body); inlineCode = InlineCodeLook(typography); chipMetrics = [:] } } }
    private(set) var body: PlatformFont
    /// How inline code looks in this type scale.
    private(set) var inlineCode: InlineCodeLook
    /// Whether links are drawn as chips (`LinkChipLook`). Setting it changes the fonts and what is drawn, but not the text: style the note again after.
    var showsLinkChips = false { didSet { model.elidesLinks = showsLinkChips } }
    private var chipMetrics: [CGFloat: LinkChipLook.Metrics] = [:]

    /// The measures of a chip whose text is set in `font`, made once for each size.
    func linkChipMetrics(for font: PlatformFont) -> LinkChipLook.Metrics {
        if let known = chipMetrics[font.pointSize] { return known }
        let made = LinkChipLook.Metrics(font: font)
        chipMetrics[font.pointSize] = made
        return made
    }
    let hiddenFont = PlatformFont.systemFont(ofSize: 0.01)

    /// Whether the text is a table's cell: only its inline elements are Markdown (see `LivePreviewModel.parse(cell:)`).
    var isCell = false

    /// The width of the text that tables and the properties box are drawn to fit (0 until it is laid out: they are shown as written
    /// until then).
    var columnWidth: CGFloat = 0

    /// The cell of a table that is being edited (the offset of the table's first character and the cell): it is drawn tinted.
    private(set) var activeCell: (table: Int, cell: TableLook.Cell)?
    /// The property whose value is being edited: its value is not drawn, the text view over it shows it.
    private(set) var activeProperty: Int?
    /// The code block whose copy button is shown (its opener's line) and whether it shows that the code was just copied, kept on its block through edits;
    /// `codeCopyButton` is what the fragments draw of it.
    private var codeCopy: CodeCopy?
    private struct CodeCopy: Equatable { var opener: Int; var copied = false }
    let codeCopyButton = CodeCopyButton()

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
    private(set) var selection = NSRange(location: 0, length: 0)
    /// Whether the text view has the focus. A picture or a table is selected, with its ring, only while it has: a note that has just been opened has its caret at the
    /// start, which is no choice of the person's, and a picture on its first line is not selected by it.
    private(set) var hasFocus = false

    /// Parses and styles all of `storage`: a note was loaded.
    func restyleAll(_ storage: NSTextStorage, selection: NSRange, folded: Set<String>? = nil) {
        self.selection = selection
        if let folded { self.folded = folded }
        codeCopy = nil
        _ = codeCopyButton.show(atLine: nil, copied: false)
        model = parsed(storage.string)
        hiddenLines = model.hiddenLines(folded: self.folded)
        apply(to: Set(model.lines.indices), in: storage)
    }

    /// The text was edited, in `edited` (its range in the new text; nil if that is not known, which styles everything).
    /// Parses again and styles only the lines that are not the same as before, the ones that were typed in (characters
    /// typed next to a hidden marker would otherwise keep its zero-size font), and the ones whose markers show or hide
    /// because the caret is, or was, in a link on them.
    func textChanged(_ storage: NSTextStorage, selection new: NSRange, edited: NSRange?) {
        let old = model, oldSelection = selection, oldHidden = hiddenLines, oldFolded = folded, oldCopy = codeCopy
        model = parsed(storage.string, afterEditing: edited)
        selection = new
        let (head, tail) = old.unchangedLines(comparedWith: model)
        // a line of the old text, as a line of the new text (nil: it was edited, or the edit changed the number of lines around it)
        let delta = model.lines.count - old.lines.count
        func newIndex(_ i: Int) -> Int? { i < head ? i : (i >= old.lines.count - tail ? i + delta : (delta == 0 ? i : nil)) }
        followRenamedFolds(from: old, newIndex: newIndex)
        // the button stays on its block, wherever the edit moved it (an edit of its opening line, which is not the block's, takes it away)
        codeCopy = oldCopy.flatMap { copy in newIndex(copy.opener).flatMap { opener in model.codeBlocks.contains { $0.opener == opener } ? CodeCopy(opener: opener, copied: copy.copied) : nil } }
        _ = showCodeCopyButton()      // the lines the edit touches are styled, and drawn, again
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
        case code(opens: Bool, closes: Bool, hidesFences: Bool, holdsCopy: Bool)         // its place in a code block's box
    }

    private func blockLooks(of model: LivePreviewModel, hidden: Set<Int>, folded: Set<String>) -> [Int: BlockLook] {
        var looks = Dictionary(uniqueKeysWithValues: hidden.map { ($0, BlockLook.folded) })
        for h in model.headings { looks[h.line] = .heading(key: h.key, canFold: h.hasContent, isFolded: folded.contains(h.key)) }
        for b in model.codeBlocks {
            for i in b.opener...b.last where looks[i] == nil {
                looks[i] = .code(opens: i == b.opener, closes: i == b.last, hidesFences: b.hidesFences, holdsCopy: b.holdsCopy(atLine: i))
            }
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

    /// Shows the copy button of the code block that has `offset` in it, or, with nil or an offset that is not in one, of none. A block's button that
    /// shows the code was copied stays so while it is the one shown. Returns the lines to draw again, by their starts (none is styled again).
    func showCodeCopy(at offset: Int?) -> [Int] {
        let block = offset.flatMap { model.codeBlock(containing: model.lineIndex(at: $0)) }.flatMap { $0.hasCode ? $0 : nil }
        codeCopy = block.map { b in CodeCopy(opener: b.opener, copied: codeCopy?.opener == b.opener && codeCopy?.copied == true) }
        return showCodeCopyButton()
    }

    /// The shown button says the code was copied, or goes back to the copy symbol. Returns the lines to draw again, by their starts.
    func setCodeCopied(_ copied: Bool) -> [Int] {
        codeCopy?.copied = copied
        return showCodeCopyButton()
    }

    /// Tells the fragments where the button of `codeCopy` is now.
    private func showCodeCopyButton() -> [Int] {
        let line = codeCopy.flatMap { shown in model.codeBlocks.first { $0.opener == shown.opener } }.map { model.lines[$0.copyLine].range.location }
        return codeCopyButton.show(atLine: line, copied: codeCopy?.copied == true)
    }

    /// What copying the code block that has `offset` in it copies: the code between its fences.
    func codeRange(containing offset: Int) -> NSRange? {
        model.codeBlock(containing: model.lineIndex(at: offset)).flatMap(model.code(of:))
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
    /// workspace did.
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
        model.elidesLinks = showsLinkChips
        return model
    }

    /// The lines that are shown as an object: a table, or only an embed of a file the workspace has or should have (not a note).
    private func objectLines(of model: LivePreviewModel) -> Set<Int> {
        guard columnWidth > 0 else { return [] }
        var lines = Set(model.tables.flatMap { Array($0.lines) })
        if let embeds { lines.formUnion(model.lines.indices.filter { i in model.lines[i].soleEmbed.map { embeds.locate($0.ref) != nil } ?? false }) }
        return lines
    }

    /// The caret moved: what is drawn for the caret's place is drawn again (an object it is in, a tag it is ending).
    func selectionChanged(_ storage: NSTextStorage, to new: NSRange) {
        let old = selection
        selection = new
        apply(to: Set(caretDependentLines(lines(touching: old)) + caretDependentLines(lines(touching: new))), in: storage)
    }

    /// The lines of `range` whose look depends on where the caret is: those of an object (selected while the caret is in it and the text has the focus, `objectLines`),
    /// a tag (one being typed at the end of its line is plain) and a diagram (shown as its code). Only they are styled again when the caret
    /// moves: a line styled again is measured again, and TextKit 2, which only estimates the height of the text it has not laid out, then moves what is shown, under
    /// the finger that is putting the caret.
    private func caretDependentLines(_ range: ClosedRange<Int>) -> [Int] {
        range.filter { i in
            i < model.lines.count && (model.objectLines.contains(i) || model.mermaid(containingLine: i) != nil
                                      || model.lines[i].inlines.contains { $0.kind == .tag })
        }
    }

    /// The text view gained or lost the focus: the object the caret is on is selected, or not. Without a `storage` (the text is being edited, and styled once that
    /// is done) it is only noted.
    func focusChanged(to focused: Bool, restyling storage: NSTextStorage?) {
        guard focused != hasFocus else { return }
        hasFocus = focused
        // only an object is selected by the focus
        if let storage { apply(to: Set(lines(touching: selection).filter { $0 < model.lines.count && model.objectLines.contains($0) }), in: storage) }
    }

    func lines(touching range: NSRange) -> ClosedRange<Int> {
        model.lineIndexes(touching: clamped(range, to: model))
    }

    private func clamped(_ range: NSRange, to model: LivePreviewModel) -> NSRange {
        let end = model.lines.last.map { NSMaxRange($0.range) } ?? 0
        let location = min(range.location, end)
        return NSRange(location: location, length: min(range.length, end - location))
    }

    /// The tables laid out for the lines being styled, by the offset of the table's first character.
    var tableLooks: [Int: TableLook] = [:]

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
        a[.link] = nil; a[.backgroundColor] = nil; a[.kern] = nil; a[PreviewDecoration.key] = nil; a[InlineCodeLook.key] = nil; a[LinkChipLook.key] = nil
        return a
    }
}
