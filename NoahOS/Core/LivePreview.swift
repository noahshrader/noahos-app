import Foundation

// What the live-preview editor needs to know about a note's Markdown: which lines are headings, list items, quotes,
// code, and where the emphasis, code spans and links sit inside a line. Read-only and UI-free: ranges (UTF-16, as
// NSRange) into the unchanged source text. The editor decides how to draw them; nothing here edits text.

nonisolated struct PreviewInline: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case bold, italic, boldItalic, strike, highlight, code
        case wikiLink(target: String, heading: String?)
        case link(href: String)
        /// `![[file]]` or `![alt](file)`. `width` is the width it asks for (`![[a.png|300]]`, `![alt|300](a.png)`), in points.
        /// A line of nothing else is shown as the file itself (`PreviewLine.soleEmbed`), anything else as written.
        case embed(EmbedRef, width: Int?)
        /// `#tag`: the whole of it, `#` included, is what shows.
        case tag
    }

    /// How an element's markers show. Formatting and links never show their Markdown, wherever the caret is (a link is edited in a sheet:
    /// `Formatting.LinkSheet`).
    enum MarkerDisplay: Sendable {
        case hidden                      // emphasis, strike, highlight, code, links
        case shown                       // embeds and tags
    }

    let kind: Kind
    let range: NSRange                   // the whole element, markers included
    let content: NSRange                 // the part that stays visible when the markers are hidden
    /// The end of a link's name that a chip does not show, which ends in an ellipsis instead: what follows the first `chipLimit - 1` characters, of a name longer than `chipLimit`. Nil for
    /// anything else, and for a name that fits.
    var elision: NSRange? = nil

    /// The most characters a link chip shows of its name (an ellipsis is one of them), as the old plugin's chips did (34).
    static let chipLimit = 34

    /// The part of `content` after its first `chipLimit - 1` characters (a character is a whole emoji or accented letter), when it has more than `chipLimit`.
    static func elision(of content: NSRange, in text: NSString) -> NSRange? {
        guard content.length > chipLimit else { return nil }
        let end = NSMaxRange(content)
        var index = content.location, count = 0, cut = content.location
        while index < end {
            if count == chipLimit - 1 { cut = index }
            index = NSMaxRange(text.rangeOfComposedCharacterSequence(at: index))
            count += 1
        }
        return count > chipLimit ? NSRange(location: cut, length: end - cut) : nil
    }

    var markers: MarkerDisplay {
        switch kind {
        case .bold, .italic, .boldItalic, .strike, .highlight, .code, .wikiLink, .link: .hidden
        case .embed, .tag: .shown
        }
    }

    /// The same element, `delta` characters further on in the text.
    func matches(_ later: PreviewInline, shiftedBy delta: Int) -> Bool {
        kind == later.kind && range.length == later.range.length && range.location + delta == later.range.location
            && content.length == later.content.length && content.location + delta == later.content.location && elision?.length == later.elision?.length
    }

    var leadingMarker: NSRange { NSRange(location: range.location, length: content.location - range.location) }
    var trailingMarker: NSRange { NSRange(location: NSMaxRange(content), length: NSMaxRange(range) - NSMaxRange(content)) }

    /// The caret or selection is in or against the element.
    func isTouched(by selection: NSRange) -> Bool { selection.location <= NSMaxRange(range) && NSMaxRange(selection) >= range.location }
}

nonisolated struct PreviewLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case quote(depth: Int)
        case bullet
        case ordered
        case task(checked: Bool)
        case fence                       // the ``` line that opens or closes a code block
        case code                        // a line inside a code block
        case rule                        // --- *** ___
        case frontmatter
        case table                       // a line of a Markdown table (see `TableBlock`)
    }

    let range: NSRange                   // the line without its line break
    let kind: Kind
    let indent: Int                      // leading whitespace, in columns (a tab counts 4)
    let markerStart: Int                 // where the marker begins (after the indentation)
    let textStart: Int                   // where the line's own text begins (after the marker and its space)
    var inlines: [PreviewInline] = []

    /// The embed this line is made of and nothing else: shown as the file itself (its Markdown is never shown).
    var soleEmbed: (ref: EmbedRef, width: Int?, inline: PreviewInline)? {
        guard kind == .paragraph, inlines.count == 1, case .embed(let ref, let width) = inlines[0].kind,
              inlines[0].range.location == textStart, NSMaxRange(inlines[0].range) == NSMaxRange(range) else { return nil }
        return (ref, width, inlines[0])
    }

    var isProse: Bool {
        switch kind {
        case .paragraph, .heading, .quote, .bullet, .ordered, .task: true
        case .fence, .code, .rule, .frontmatter, .table: false
        }
    }

    /// Part of the line that never shows: a heading's `## `, a quote's `> `, a rule's dashes, a bullet's or checkbox's
    /// marker (the editor draws the bullet or box instead) and the indentation of any list item (the editor indents the
    /// paragraph instead). The caret never rests inside it, and Backspace at its end removes it.
    var hiddenPrefix: NSRange? {
        switch kind {
        case .heading, .quote, .bullet, .task: NSRange(location: range.location, length: textStart - range.location)
        case .rule: range
        case .ordered: indent > 0 ? NSRange(location: range.location, length: markerStart - range.location) : nil
        default: nil
        }
    }

    /// The inline elements whose markers never show (frontmatter is shown as written).
    var hiddenMarkerInlines: [PreviewInline] { kind == .frontmatter ? [] : inlines.filter { $0.markers == .hidden } }

    /// `later` is this same line, `delta` characters further on in the text: same kind, same markers, same elements.
    func matches(_ later: PreviewLine, shiftedBy delta: Int) -> Bool {
        kind == later.kind && indent == later.indent && range.length == later.range.length
            && range.location + delta == later.range.location && markerStart + delta == later.markerStart && textStart + delta == later.textStart
            && inlines.count == later.inlines.count && zip(inlines, later.inlines).allSatisfy { $0.matches($1, shiftedBy: delta) }
    }
}

/// What the formatting controls should show for the caret.
nonisolated struct CaretFormat: Equatable, Sendable {
    var heading: Int?
    var bullet = false, ordered = false, task = false, quote = false, codeBlock = false
    var bold = false, italic = false, strike = false, code = false
    /// The caret is in a link (which is edited in a sheet).
    var link = false

    /// An ordinary paragraph: none of the block styles.
    var isBody: Bool { heading == nil && !bullet && !ordered && !task && !quote && !codeBlock }
}

/// A heading with the lines under it, which can be folded away. Obsidian and Apple Notes fold the same way: a heading's
/// section runs to the next heading of the same level or a higher one, so a folded section takes its sub-headings with it.
nonisolated struct FoldableHeading: Equatable, Sendable {
    let line: Int
    let level: Int
    /// What names this heading in the note's saved folds, in any session and on any device: its level and text, and how many
    /// headings before it have the same (a second "## Notes" is `2|Notes|1`). Renaming a heading gives it a new key, so a fold
    /// belongs to the heading's name.
    let key: String
    /// The lines under it: from the one after the heading to the one before the next heading that ends the section.
    let section: Range<Int>
    /// Whether there is anything under it to fold: a section of blank lines is not folded.
    let hasContent: Bool
}

/// A fenced code block: the lines from its opening fence to its closing one (or, if it never closes, to the end of the note).
nonisolated struct CodeBlock: Equatable, Sendable {
    let opener: Int
    let closer: Int?
    /// The block's last line: its closing fence, or the last line of the note.
    let last: Int

    /// Whether there is a line between the fences (or, in a block that never closes, under the opening one).
    var hasCode: Bool { (closer ?? last + 1) - opener >= 2 }

    /// A closed block with code in it shows as a box with no fences: they take up padding, not text. A block without code,
    /// or one that never closes, shows its fences as written, so the person can see what they typed and finish it.
    var hidesFences: Bool { closer != nil && hasCode }

    /// The line that draws the block's copy button: the first with anything to see, the code's first line when the fences are hidden.
    var copyLine: Int { hidesFences ? opener + 1 : opener }
    /// Whether line `index` holds the block's copy button: its `copyLine`, in a block that has code to copy.
    func holdsCopy(atLine index: Int) -> Bool { hasCode && index == copyLine }
}

/// A Markdown table: its lines (the header, the delimiter and the rows), the text they take, and the table they hold.
nonisolated struct TableBlock: Equatable, Sendable {
    let lines: ClosedRange<Int>
    /// From the start of the first line to the end of the last, without its line break.
    let range: NSRange
    let table: MarkdownTable
}

/// A fenced code block whose language is `mermaid`, closed and with something in it: shown as the diagram it describes while the caret is
/// not in it, and as the code it is while it is.
nonisolated struct MermaidBlock: Equatable, Sendable {
    /// From the opening fence to the closing one.
    let lines: ClosedRange<Int>
    /// What is between the fences, as written.
    let source: String
}

/// A note's frontmatter, when it is shown as properties: a locked block at the top of the note. The caret never rests in it and
/// nothing in it can be changed; its lines are the fences and what is between them.
nonisolated struct PropertiesBlock: Equatable, Sendable {
    let lines: ClosedRange<Int>
    /// From the start of the opening fence to the end of the closing one, without its line break.
    let range: NSRange
    let properties: [NoteProperty]
}

nonisolated struct LivePreviewModel: Equatable, Sendable {
    let lines: [PreviewLine]
    let headings: [FoldableHeading]
    let codeBlocks: [CodeBlock]
    let tables: [TableBlock]
    /// The note's properties, if its frontmatter is made of ones that can be shown (`NoteProperties.parse`).
    let properties: PropertiesBlock?
    /// The diagrams written in the note, as code blocks of the language `mermaid`.
    private(set) var mermaid: [MermaidBlock] = []
    /// The lines shown as an object: a table, or a `soleEmbed` of a picture or another file (which the editor knows from the
    /// workspace, not the text). An object is selected and deleted whole, and no text is typed into it. The tables' lines are here
    /// from the start; the editor adds the files after parsing.
    var objectLines: Set<Int>
    /// Whether the links' names are cut where `PreviewInline.elision` says (they are, while links are chips): what is cut shows no more, as a closing marker does.
    var elidesLinks = false

    /// What of `inline` shows no more after its name: its closing marker, and the end of a name that is cut.
    func trailingHidden(of inline: PreviewInline) -> NSRange {
        guard elidesLinks, let cut = inline.elision else { return inline.trailingMarker }
        return NSRange(location: cut.location, length: NSMaxRange(inline.range) - cut.location)
    }

    init(lines: [PreviewLine], headings: [FoldableHeading], tables: [TableBlock] = [], properties: PropertiesBlock? = nil) {
        self.lines = lines; self.headings = headings; self.tables = tables; self.properties = properties
        objectLines = Set(tables.flatMap { Array($0.lines) })
        var blocks: [CodeBlock] = []
        var open: Int?
        for (i, line) in lines.enumerated() where line.kind == .fence {
            if let o = open { blocks.append(CodeBlock(opener: o, closer: i, last: i)); open = nil } else { open = i }
        }
        if let o = open { blocks.append(CodeBlock(opener: o, closer: nil, last: lines.count - 1)) }
        codeBlocks = blocks
    }

    /// The table that has line `index` among its lines.
    func table(containingLine index: Int) -> TableBlock? { tables.first { $0.lines.contains(index) } }

    /// The block with room of its own below it (`Typography.room(between:and:)`) that line `index` ends: a heading, or a table's last row; nil for any other line.
    func spacedBlock(endingAt index: Int) -> Typography.SpacedBlock? {
        if case .heading(let level) = lines[index].kind { return .heading(level) }
        return table(containingLine: index)?.lines.upperBound == index ? .table : nil
    }

    /// The block with room of its own above it that line `index` starts: a heading, or a table's first row; nil for any other line.
    func spacedBlock(startingAt index: Int) -> Typography.SpacedBlock? {
        if case .heading(let level) = lines[index].kind { return .heading(level) }
        return table(containingLine: index)?.lines.lowerBound == index ? .table : nil
    }

    /// The diagram that has line `index` among its lines.
    func mermaid(containingLine index: Int) -> MermaidBlock? { mermaid.first { $0.lines.contains(index) } }

    /// The lines of the object that line `index` is part of: a table's, or the line itself for a file.
    func objectBlock(at index: Int) -> ClosedRange<Int> { table(containingLine: index)?.lines ?? index...index }

    /// The foldable heading on line `index` (`headings` are in line order).
    func heading(atLine index: Int) -> FoldableHeading? {
        var lo = 0, hi = headings.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if headings[mid].line < index { lo = mid + 1 } else { hi = mid }
        }
        return lo < headings.count && headings[lo].line == index ? headings[lo] : nil
    }

    /// The lines that are out of sight when the headings named in `folded` are folded (a folded heading's own line is not one).
    func hiddenLines(folded: Set<String>) -> Set<Int> {
        var hidden = Set<Int>()
        for heading in headings where heading.hasContent && folded.contains(heading.key) { hidden.formUnion(heading.section) }
        return hidden
    }

    /// The fold that hides line `index`: the outermost folded heading whose section holds it.
    func fold(hiding index: Int, folded: Set<String>) -> FoldableHeading? {
        headings.first { $0.hasContent && folded.contains($0.key) && $0.section.contains(index) }
    }

    /// The keys of `folded` that name a heading in this note that can be folded.
    func foldKeys(in folded: Set<String>) -> Set<String> {
        Set(headings.filter(\.hasContent).map(\.key)).intersection(folded)
    }

    /// After an edit: how many lines at the start and at the end of `self` are unchanged in `new`. Whatever lies between
    /// has to be styled again. Lines after the edit have moved by the change in length.
    func unchangedLines(comparedWith new: LivePreviewModel) -> (head: Int, tail: Int) {
        let shortest = min(lines.count, new.lines.count)
        var head = 0
        while head < shortest, lines[head].matches(new.lines[head], shiftedBy: 0) { head += 1 }
        let delta = new.endOffset - endOffset
        var tail = 0
        while tail < shortest - head, lines[lines.count - 1 - tail].matches(new.lines[new.lines.count - 1 - tail], shiftedBy: delta) { tail += 1 }
        return (head, tail)
    }

    /// Where the text ends.
    var endOffset: Int { lines.last.map { NSMaxRange($0.range) } ?? 0 }

    /// Index of the line the offset belongs to (an offset at a line's end, before its break, belongs to that line).
    func lineIndex(at offset: Int) -> Int { Self.lineIndex(at: offset, in: lines) }

    private static func lineIndex(at offset: Int, in lines: [PreviewLine]) -> Int {
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].range.location <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The lines a selection touches.
    func lineIndexes(touching selection: NSRange) -> ClosedRange<Int> {
        lineIndex(at: selection.location)...lineIndex(at: NSMaxRange(selection))
    }

    func format(at selection: NSRange) -> CaretFormat {
        var f = CaretFormat()
        let line = lines[lineIndex(at: selection.location)]
        switch line.kind {
        case .heading(let level): f.heading = level
        case .bullet: f.bullet = true
        case .ordered: f.ordered = true
        case .task: f.task = true
        case .quote: f.quote = true
        case .fence, .code: f.codeBlock = true
        case .paragraph, .rule, .frontmatter, .table: break
        }
        for inline in line.inlines where selection.location >= inline.content.location && selection.location <= NSMaxRange(inline.content) {
            switch inline.kind {
            case .bold: f.bold = true
            case .italic: f.italic = true
            case .boldItalic: f.bold = true; f.italic = true
            case .strike: f.strike = true
            case .code: f.code = true
            case .link, .wikiLink: f.link = true
            default: break
            }
        }
        return f
    }

    /// Where a caret that was moved from `old` to `new` should rest. Markers that never show take no room, so a caret
    /// must not rest inside them (a typed character there would break the marker) and an arrow key must not spend a
    /// press moving across nothing:
    /// - the properties: the caret goes where the text under them starts, resting there as it would on that line;
    /// - a hidden line prefix (`## `, `> `, a bullet's marker, a rule): arriving inside it lands at the start of the
    ///   line's text, and stepping left from there goes to the end of the previous line;
    /// - a hidden code fence: the caret goes into the block or past it;
    /// - hidden emphasis or code markers: the two spots either side of a marker look the same, so the caret rests
    ///   outside the element, and a step across a marker goes on to the next visible character.
    func restingCaret(_ new: Int, from old: Int) -> Int {
        guard new >= 0, new <= endOffset else { return new }
        let index = lineIndex(at: new)
        if let block = properties, block.lines.contains(index) {
            let after = afterProperties(of: block)
            return isInProperties(after) ? after : restingCaret(after, from: after)   // after them, unless they are the whole note
        }
        if isHiddenFence(index) { return caretBeside(hiddenFence: index, from: old) }
        let line = lines[index]
        if objectLines.contains(index) {
            // an object is one place for the caret, at the end of its last line, where it is selected; a step left from there leaves it
            let block = objectBlock(at: index)
            let start = lines[block.lowerBound].range.location, end = NSMaxRange(lines[block.upperBound].range)
            if new == old - 1, old == end, start > 0 { return start - 1 }
            return end
        }
        if let hidden = line.hiddenPrefix, hidden.length > 0, NSLocationInRange(new, hidden) {
            if old == NSMaxRange(hidden) && new == NSMaxRange(hidden) - 1 && line.range.location > 0 { return line.range.location - 1 }
            return NSMaxRange(hidden)
        }
        let step = abs(new - old) == 1, right = new > old
        var caret = new
        for _ in 0..<4 {   // nested elements can put one marker right against another
            var settled = true
            for inline in line.hiddenMarkerInlines {
                let leading = inline.leadingMarker, trailing = trailingHidden(of: inline)
                if caret > leading.location && caret <= NSMaxRange(leading) {
                    caret = step && right ? NSMaxRange(leading) + 1 : leading.location
                    settled = false; break
                }
                if caret >= trailing.location && caret < NSMaxRange(trailing) {
                    caret = step && !right ? trailing.location - 1 : NSMaxRange(trailing)
                    settled = false; break
                }
            }
            if settled { break }
        }
        return caret
    }

    // MARK: Properties

    /// Where the text under the properties starts, or, when they are the whole note, where they end.
    private func afterProperties(of block: PropertiesBlock) -> Int {
        block.lines.upperBound + 1 < lines.count ? lines[block.lines.upperBound + 1].range.location : NSMaxRange(block.range)
    }

    /// Whether the text at `offset` is the properties' (or the caret there is resting against them, with no text under them).
    func isInProperties(_ offset: Int) -> Bool { properties.map { $0.lines.contains(lineIndex(at: offset)) } ?? false }

    /// Whether the caret at `offset` is on something that is shown as an object (a table, a picture, the properties) and has no text.
    func isObject(at offset: Int) -> Bool { objectLines.contains(lineIndex(at: offset)) || isInProperties(offset) }

    /// Where the note's text starts: its beginning, or, with properties, the line under them.
    var textStart: Int { properties.map(afterProperties) ?? 0 }

    /// The first place the caret can be in the text: `textStart`, rested (after a heading's or a list item's hidden marker, at the end of an object). Left there
    /// goes on up to the title.
    var firstCaret: Int { restingCaret(textStart, from: textStart) }

    /// Whether Backspace at `caret` goes up to the title: where, with a line above, it would take the line up to join that one (`joinPoint`), on the text's first line.
    func isAtTextStart(_ caret: Int) -> Bool {
        if caret == textStart { return true }
        let line = lines[lineIndex(at: textStart)]
        return line.range.location == textStart && caret == joinPoint(of: line)
    }

    /// Where Backspace takes a line up to join the one above, rather than taking off a marker or deleting a character: the start of a heading's words,
    /// whose style goes up with them, and the start of any other line. (A list item's or a quote's marker is taken off first, `backspace(at:in:)`.)
    private func joinPoint(of line: PreviewLine) -> Int {
        if case .heading = line.kind, let hidden = line.hiddenPrefix, hidden.length > 0 { return NSMaxRange(hidden) }
        return line.range.location
    }

    /// The fenced block a line belongs to.
    func codeBlock(containing index: Int) -> CodeBlock? {
        var lo = 0, hi = codeBlocks.count
        while lo < hi {   // the first block that starts after the line; the one before it is the only candidate
            let mid = (lo + hi) / 2
            if codeBlocks[mid].opener <= index { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 && index <= codeBlocks[lo - 1].last ? codeBlocks[lo - 1] : nil
    }

    /// What the block holds: the lines between its fences (to the end of the note, if it never closes), from the start of the first to the end of the last,
    /// which is what is copied. Nil for a block with nothing in it.
    func code(of block: CodeBlock) -> NSRange? {
        guard block.hasCode else { return nil }
        let first = block.opener + 1, last = block.closer.map { $0 - 1 } ?? block.last
        let start = lines[first].range.location
        return NSRange(location: start, length: NSMaxRange(lines[last].range) - start)
    }

    /// Down (or Right, at the very end of the line) from a code block's last line: the arrow makes a new line below the block and
    /// goes on it, rather than on to whatever is there. Where the line below the block is already empty it goes there, and
    /// where the caret is not on the last line of the code (or the block is not closed) the key moves the caret as it does anywhere.
    /// `onLastVisualLine`: the caret is on the last of the lines the code line wraps to; Down from an earlier one moves within the line.
    func lineBelowCodeBlock(from caret: Int, onLastVisualLine: Bool = true, atEndOfLine: Bool = false) -> TextEdit? {
        let i = lineIndex(at: caret)
        guard let block = codeBlock(containing: i), block.hidesFences, let closer = block.closer, i == closer - 1, onLastVisualLine,
              !atEndOfLine || caret == NSMaxRange(lines[i].range) else { return nil }
        if closer + 1 < lines.count, lines[closer + 1].range.length == 0 { return nil }   // an empty line is there to go to
        let end = NSMaxRange(lines[closer].range)
        return TextEdit(range: NSRange(location: end, length: 0), replacement: "\n", selection: NSRange(location: end + 1, length: 0))
    }

    /// A fence that is not shown (see `CodeBlock.hidesFences`).
    func isHiddenFence(_ index: Int) -> Bool { lines[index].kind == .fence && codeBlock(containing: index)?.hidesFences == true }

    /// Where a caret that was put on a hidden fence goes instead: into the block, unless it was in the code (at `old`) and is leaving it, when it goes on to the
    /// line beyond the fence. A fence is not text the person can be at; its line is the box's room above or below the code, so a tap there from outside the block
    /// is in it, wherever the caret was, and an arrow key from the code goes out.
    private func caretBeside(hiddenFence i: Int, from old: Int) -> Int {
        guard let block = codeBlock(containing: i) else { return lines[i].range.location }
        func end(_ line: Int) -> Int { NSMaxRange(lines[line].range) }
        let leaving = code(of: block).map { NSLocationInRange(old, $0) || old == NSMaxRange($0) } ?? false
        if i == block.opener {
            if !leaving { return lines[i + 1].range.location }                               // in
            return i > 0 ? restingCaret(end(i - 1), from: end(i - 1) + 1) : lines[i + 1].range.location   // out, up
        }
        if !leaving { return end(i - 1) }                                                    // in, at the end of the code
        let next = i + 1
        return next < lines.count ? restingCaret(lines[next].range.location, from: lines[next].range.location - 1) : end(i - 1)   // out, down
    }

    /// Backspace. Where it would delete something that is not there to see, it deletes what is shown instead: at the
    /// start of a heading, quote, list item or rule it removes the hidden marker (turning the line into plain text; a heading under an
    /// empty line instead takes that line away and keeps its level, and an empty heading is taken away whole), and
    /// just after a styled span it deletes the span's last character, not half of its closing marker. Nil: an ordinary
    /// backspace.
    func backspace(at caret: Int, in text: String) -> TextEdit? {
        let index = lineIndex(at: caret)
        let line = lines[index]
        if objectLines.contains(index) { return removal(ofObject: index) }
        // under an object, a line with text is not joined to it (that would show the object's Markdown); the object is selected
        if caret == line.range.location, index > 0, objectLines.contains(index - 1), line.range.length > 0 { return selection(ofObject: index - 1) }
        if caret == line.range.location {
            // at the start of a code block's first line there is nothing before it to delete: the block turns back into text
            if let block = codeBlock(containing: index), block.hidesFences, index == block.opener + 1 {
                return Formatting.toggleCodeBlock(in: text, selection: NSRange(location: caret, length: 0))
            }
            // the closing fence before this line is not there to delete: the caret goes to the end of the code, and an empty line (the one Down
            // makes under a block) is taken away on the way, so that Backspace undoes it
            if index >= 2, isHiddenFence(index - 1) {
                let removed = line.range.length == 0 ? NSRange(location: caret - 1, length: 1) : NSRange(location: caret, length: 0)
                return TextEdit(range: removed, replacement: "", selection: NSRange(location: NSMaxRange(lines[index - 2].range), length: 0))
            }
        }
        // at the start of a heading's words (`joinPoint`), with a line above (at the text's start Backspace goes up to the title, `isAtTextStart`), the heading
        // goes up a line, and its style is never taken off where it stands:
        if case .heading = line.kind, let hidden = line.hiddenPrefix, hidden.length > 0, caret == joinPoint(of: line),
           index > 0, line.range.location > textStart, !objectLines.contains(index - 1) {
            let above = lines[index - 1].range
            // with nothing written in it, it is taken away whole with the line break before it, as an empty line is: the caret goes to the end of the line above
            if caret == NSMaxRange(line.range) {
                return TextEdit(range: NSRange(location: NSMaxRange(above), length: NSMaxRange(line.range) - NSMaxRange(above)), replacement: "", selection: NSRange(location: NSMaxRange(above), length: 0))
            }
            // under an empty line, that line goes and the heading moves up as it is (as it moves down, still a heading, when a line is made above it)
            if above.length == 0 {
                return TextEdit(range: NSRange(location: above.location, length: 1), replacement: "", selection: NSRange(location: caret - 1, length: 0))
            }
            // under a code block's hidden closing fence, which is not to be joined into, the caret goes to the end of the code
            if index >= 2, isHiddenFence(index - 1) {
                return TextEdit(range: NSRange(location: caret, length: 0), replacement: "", selection: NSRange(location: NSMaxRange(lines[index - 2].range), length: 0))
            }
            // under a line with text, its words join the line's end, where the caret is, and the marker goes with the line break, as a paragraph joins the one above
            return TextEdit(range: NSRange(location: NSMaxRange(above), length: NSMaxRange(hidden) - NSMaxRange(above)), replacement: "", selection: NSRange(location: NSMaxRange(above), length: 0))
        }
        if let hidden = line.hiddenPrefix, hidden.length > 0, caret == NSMaxRange(hidden) {
            return TextEdit(range: hidden, replacement: "", selection: NSRange(location: hidden.location, length: 0))
        }
        // after a link drawn as a chip (`elidesLinks`) the chip is one thing, not a name that is trimmed a character at a time: Backspace selects all of it, and a second one deletes it
        if let chip = chipEnding(at: caret, in: line) { return TextEdit(range: NSRange(location: caret, length: 0), replacement: "", selection: chip.range) }
        guard caret > 0 else { return nil }
        return deletion(of: caret - 1, line: lines[lineIndex(at: caret - 1)], caret: caret, in: text)
    }

    /// The link, drawn as a chip, that ends where `caret` is in `line`: nil while links are not chips (`elidesLinks`), and for what is not a link.
    private func chipEnding(at caret: Int, in line: PreviewLine) -> PreviewInline? {
        guard elidesLinks else { return nil }
        return line.hiddenMarkerInlines.first { inline in
            switch inline.kind {
            case .link, .wikiLink: NSMaxRange(inline.range) == caret && inline.content.length > 0
            default: false
            }
        }
    }

    /// Deleting an object takes all its lines and one line break, so no empty line is left where it was.
    func removal(ofObject index: Int) -> TextEdit {
        let block = objectBlock(at: index)
        let first = lines[block.lowerBound].range, last = lines[block.upperBound].range
        if block.upperBound + 1 < lines.count {
            return TextEdit(range: NSRange(location: first.location, length: NSMaxRange(last) + 1 - first.location), replacement: "", selection: NSRange(location: first.location, length: 0))
        }
        let start = max(first.location - 1, 0)   // the last lines of the note: the break before them goes
        return TextEdit(range: NSRange(location: start, length: NSMaxRange(last) - start), replacement: "", selection: NSRange(location: start, length: 0))
    }

    private func selection(ofObject index: Int) -> TextEdit {
        let end = NSMaxRange(lines[objectBlock(at: index).upperBound].range)
        return TextEdit(range: NSRange(location: end, length: 0), replacement: "", selection: NSRange(location: end, length: 0))
    }

    /// Whether an edit must not be made: anything in or against the properties, and text typed or pasted with the caret in an
    /// object, which has none to edit. (A line break can be, to go on below an object; a selection that is replaced is replaced.)
    func blocksEdit(in range: NSRange, replacement: String) -> Bool {
        if let block = properties {   // the properties cannot be changed: only a line break after them, which makes a line to write on
            let end = NSMaxRange(block.range)
            let isLineBreakAfter = range.length == 0 && range.location == end && replacement.hasPrefix("\n")
            if range.location <= end, !isLineBreakAfter { return true }
        }
        guard range.length == 0, !objectLines.isEmpty, range.location <= endOffset else { return false }
        let index = lineIndex(at: range.location)
        guard objectLines.contains(index) else { return false }
        return !(range.location == NSMaxRange(lines[objectBlock(at: index).upperBound].range) && replacement.hasPrefix("\n"))   // a line break at its end goes on below it
    }

    /// What a change to `range` replaces, as the person sees it. Selecting the first character of a list item or heading (a tap, the handles) starts
    /// the selection where the line does, as the marker and indentation that come before that character are part of the selection though they are hidden; typing
    /// over it must leave them, or the line is no longer a list item. A selection that starts in a line's hidden marker and goes on into its
    /// own text starts after the marker instead. Any other range is as it was.
    func visibleRange(of range: NSRange) -> NSRange {
        guard range.length > 0, !lines.isEmpty, range.location <= endOffset else { return range }
        let line = lines[lineIndex(at: range.location)]
        guard let hidden = line.hiddenPrefix, hidden.length > 0, line.isProse, NSLocationInRange(range.location, hidden),
              NSMaxRange(range) > NSMaxRange(hidden), NSMaxRange(range) <= NSMaxRange(line.range) else { return range }
        return NSRange(location: NSMaxRange(hidden), length: NSMaxRange(range) - NSMaxRange(hidden))
    }

    /// Deleting a selection (Backspace or Delete over it), where `visibleRange` says it is not all of what it covers: the edit that leaves the line's marker. Nil: an ordinary delete.
    func deletion(ofSelection selection: NSRange) -> TextEdit? {
        let range = visibleRange(of: selection)
        return range == selection ? nil : TextEdit(range: range, replacement: "", selection: NSRange(location: range.location, length: 0))
    }

    /// Where something that is put at `offset` goes: after the object, if `offset` is in one.
    func placeOutsideObject(_ offset: Int) -> Int {
        guard !lines.isEmpty, offset <= endOffset else { return offset }
        let index = lineIndex(at: offset)
        if let block = properties, block.lines.contains(index) { return afterProperties(of: block) }
        return objectLines.contains(index) ? NSMaxRange(lines[objectBlock(at: index).upperBound].range) : offset
    }

    /// Forward delete, the same way: before a styled span it deletes the span's first character.
    func deleteForward(at caret: Int, in text: String) -> TextEdit? {
        guard !lines.isEmpty else { return nil }
        let index = lineIndex(at: caret)
        if objectLines.contains(index) { return removal(ofObject: index) }
        // above an object, a line with text is not joined to it; the object is selected
        if caret == NSMaxRange(lines[index].range), index + 1 < lines.count, objectLines.contains(index + 1), lines[index].range.length > 0 { return selection(ofObject: index + 1) }
        guard caret < endOffset else { return nil }
        // the line break before a hidden fence is not there to delete: it would join the fence to this line and break the block
        if caret == NSMaxRange(lines[index].range), index + 1 < lines.count, isHiddenFence(index + 1) {
            return TextEdit(range: NSRange(location: caret, length: 0), replacement: "", selection: NSRange(location: caret, length: 0))
        }
        return deletion(of: caret, line: lines[index], caret: caret, in: text)
    }

    /// Deleting the character at `index` (a character is a whole emoji or accented letter, not a code unit) when that
    /// would reach into a hidden marker, or would leave an empty `****` behind: the character the user sees goes, and the
    /// whole element when it was its only character.
    private func deletion(of index: Int, line: PreviewLine, caret: Int, in text: String) -> TextEdit? {
        var victim = index, redirected = false
        for inline in line.hiddenMarkerInlines {
            if NSLocationInRange(victim, inline.leadingMarker) { victim = inline.content.location; redirected = true }
            else if NSLocationInRange(victim, trailingHidden(of: inline)) { victim = trailingHidden(of: inline).location - 1; redirected = true }
        }
        let character = (text as NSString).rangeOfComposedCharacterSequence(at: victim)
        if let only = line.hiddenMarkerInlines.first(where: { $0.content == character }) {
            return TextEdit(range: only.range, replacement: "", selection: NSRange(location: only.range.location, length: 0))
        }
        guard redirected else { return nil }
        let after = character.location < caret ? caret - character.length : caret
        return TextEdit(range: character, replacement: "", selection: NSRange(location: after, length: 0))
    }

    // MARK: Parsing

    private static let rule = try! NSRegularExpression(pattern: #"^ {0,3}([-*_])(?: *\1){2,} *$"#)

    private static let boldItalic = try! NSRegularExpression(pattern: #"(?<![\\*])\*\*\*(?=[^\s*])(.+?)(?<=[^\s*])\*\*\*(?!\*)"#)
    private static let bold = try! NSRegularExpression(pattern: #"(?<![\\*])\*\*(?=[^\s*])(.+?)(?<=[^\s*])\*\*(?!\*)|(?<![\\\p{L}\p{N}_])__(?=[^\s_])(.+?)(?<=[^\s_])__(?![\p{L}\p{N}_])"#)
    private static let italic = try! NSRegularExpression(pattern: #"(?<![\\*])\*(?=[^\s*])([^*\n]+?)(?<=[^\s*])\*(?!\*)|(?<![\\\p{L}\p{N}_])_(?=[^\s_])([^_\n]+?)(?<=[^\s_])_(?![\p{L}\p{N}_])"#)
    private static let strike = try! NSRegularExpression(pattern: #"(?<![\\~])~~(?=[^\s~])(.+?)(?<=[^\s~])~~(?!~)"#)
    private static let highlight = try! NSRegularExpression(pattern: #"(?<![\\=])==(?=[^\s=])(.+?)(?<=[^\s=])==(?!=)"#)
    /// The width a `|300` after an embed's name or alt text asks for.
    static func embedWidth(_ alias: String) -> Int? {
        let width = alias.trimmingCharacters(in: .whitespaces).split(separator: "x").first.flatMap { Int($0) }   // `300x200` asks for 300
        return width.flatMap { $0 > 0 ? $0 : nil }
    }

    /// `[text](address)`; an address may have one level of parentheses in it, as a Wikipedia article's does (`…/Swift_(programming_language)`).
    private static let markdownLink = try! NSRegularExpression(pattern: #"(?<![!\\])\[([^\]\n]+)\]\(((?:[^()\n]|\([^()\n]*\))*)\)"#)

    static func parse(_ text: String) -> LivePreviewModel { parse(text, inCell: false) }

    /// The text of a table's cell: only its inline elements (`**bold**`, links, code) are Markdown; a `#` or `- ` at the start of it
    /// is just text, as it is in a table.
    static func parse(cell text: String) -> LivePreviewModel { parse(text, inCell: true) }

    private static func parse(_ text: String, inCell: Bool) -> LivePreviewModel {
        let ns = text as NSString
        let (lines, tables, frontmatter) = parseLines(text, inCell: inCell)
        let model = LivePreviewModel(lines: lines, headings: inCell ? [] : foldableHeadings(in: lines, of: ns), tables: tables,
                                     properties: inCell ? nil : propertiesBlock(frontmatter: frontmatter, in: lines, of: ns))
        return inCell ? model : model.findingDiagrams(in: ns)
    }

    /// The model with the diagrams in `text` found: the code blocks that are `mermaid`'s.
    func findingDiagrams(in text: NSString) -> LivePreviewModel {
        var model = self
        model.mermaid = Self.mermaidBlocks(of: codeBlocks, in: lines, of: text)
        return model
    }

    /// The lines of `text` with their elements, and the tables and the frontmatter among them: what is read from the text itself, of which the rest of the model is made.
    static func parseLines(_ text: String, inCell: Bool) -> (lines: [PreviewLine], tables: [TableBlock], frontmatter: NSRange?) {
        let ns = text as NSString
        let chars = Array(text.utf16)
        let blocks = MarkdownBlocks.scan(text)
        var lines = classifyLines(chars, blocks: blocks)
        if inCell {
            lines = lines.map { PreviewLine(range: $0.range, kind: .paragraph, indent: 0, markerStart: $0.range.location, textStart: $0.range.location) }
        }
        let tables = inCell ? [] : findTables(in: &lines, text: ns)

        // Inline elements are found in the whole text at once, then handed to the line they sit in. A candidate is
        // dropped if it only partly overlaps one already accepted (priority order), or sits in code or in a link's markers.
        var byLine: [Int: [PreviewInline]] = [:]
        func offer(_ shown: PreviewInline, allowInFrontmatter: Bool = false) {
            var inline = shown
            switch inline.kind {
            case .link, .wikiLink: inline.elision = PreviewInline.elision(of: inline.content, in: ns)
            default: break
            }
            let i = lineIndex(at: inline.range.location, in: lines)
            let line = lines[i]
            guard (line.isProse && inline.range.location >= line.textStart) || (allowInFrontmatter && line.kind == .frontmatter),
                  NSMaxRange(inline.range) <= NSMaxRange(line.range) else { return }
            for other in byLine[i] ?? [] where NSIntersectionRange(other.range, inline.range).length > 0 {
                if other.kind == .code && NSIntersectionRange(other.range, inline.range) == inline.range { return }   // inside code: verbatim
                if inline.range.location >= other.content.location && NSMaxRange(inline.range) <= NSMaxRange(other.content) { continue }   // nested
                if other.range.location >= inline.content.location && NSMaxRange(other.range) <= NSMaxRange(inline.content) { continue }   // wraps it
                return
            }
            byLine[i, default: []].append(inline)
        }
        let full = NSRange(location: 0, length: ns.length)
        for span in blocks.codeSpans { offer(PreviewInline(kind: .code, range: span, content: NSRange(location: span.location + 1, length: span.length - 2))) }
        for link in WikiLinkFinder.find(in: text, blocks: blocks) {
            if link.isEmbed {
                offer(PreviewInline(kind: .embed(EmbedRef(raw: link.target, kind: .wiki), width: link.alias.flatMap(Self.embedWidth)), range: link.range, content: link.range))
                continue
            }
            // the visible part is the alias if there is one, else the whole text between the brackets
            let inner = NSRange(location: link.range.location + 2, length: link.range.length - 4)
            var content = inner
            if let alias = link.alias {
                let aliasLength = (alias as NSString).length
                content = NSRange(location: NSMaxRange(inner) - aliasLength, length: aliasLength)
            }
            offer(PreviewInline(kind: .wikiLink(target: link.target, heading: link.heading), range: link.range, content: content), allowInFrontmatter: true)
        }
        for m in EmbedFinder.markdown.matches(in: text, range: full) {
            guard let target = EmbedFinder.markdownTarget(ns.substring(with: m.range(at: 2))) else { continue }   // a web image is never fetched
            let alt = ns.substring(with: m.range(at: 1))
            let width = alt.lastIndex(of: "|").flatMap { embedWidth(String(alt[alt.index(after: $0)...])) }   // `![alt|300](a.png)`
            offer(PreviewInline(kind: .embed(EmbedRef(raw: target, kind: .markdown), width: width), range: m.range, content: m.range))
        }
        for m in markdownLink.matches(in: text, range: full) {
            offer(PreviewInline(kind: .link(href: ns.substring(with: m.range(at: 2))), range: m.range, content: m.range(at: 1)))
        }
        func emphasis(_ regex: NSRegularExpression, _ kind: PreviewInline.Kind, marker: Int) {
            for m in regex.matches(in: text, range: full) {
                offer(PreviewInline(kind: kind, range: m.range,
                                    content: NSRange(location: m.range.location + marker, length: m.range.length - 2 * marker)))
            }
        }
        emphasis(boldItalic, .boldItalic, marker: 3)
        emphasis(bold, .bold, marker: 2)
        emphasis(italic, .italic, marker: 1)
        emphasis(strike, .strike, marker: 2)
        emphasis(highlight, .highlight, marker: 2)
        // A tag is where nothing else already is: not in code, and not in the address or the name of a link (`[[#Heading]]`, `](#anchor)`).
        let linkLike = byLine.values.joined().filter { inline in
            switch inline.kind { case .code, .wikiLink, .link, .embed: true; case .bold, .italic, .boldItalic, .strike, .highlight, .tag: false }
        }
        for m in TagParser.inline.matches(in: text, range: full) where !linkLike.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) {
            offer(PreviewInline(kind: .tag, range: m.range, content: m.range))
        }

        for (i, inlines) in byLine { lines[i].inlines = inlines.sorted { $0.range.location < $1.range.location } }
        return (lines, tables, blocks.frontmatter)
    }

    /// The closed code blocks with code in them whose opening fence names the language `mermaid` (`` ```mermaid ``, or with `~~~`).
    private static func mermaidBlocks(of blocks: [CodeBlock], in lines: [PreviewLine], of text: NSString) -> [MermaidBlock] {
        blocks.compactMap { block in
            guard let closer = block.closer, block.hidesFences else { return nil }
            let opener = text.substring(with: lines[block.opener].range).drop { $0 == " " || $0 == "`" || $0 == "~" }
            guard opener.trimmingCharacters(in: .whitespaces).lowercased() == "mermaid" else { return nil }
            let first = lines[block.opener + 1].range.location, last = NSMaxRange(lines[closer - 1].range)
            return MermaidBlock(lines: block.opener...closer, source: text.substring(with: NSRange(location: first, length: last - first)))
        }
    }

    /// The frontmatter, when everything in it can be shown as properties (`NoteProperties.layout`): the opening and the closing fence
    /// and what is between them. Otherwise nil, and it is shown as it is written.
    static func propertiesBlock(frontmatter: NSRange?, in lines: [PreviewLine], of text: NSString) -> PropertiesBlock? {
        guard let front = frontmatter, let layout = NoteProperties.layout(in: text, frontmatter: front),
              let last = lines.firstIndex(where: { NSMaxRange($0.range) == NSMaxRange(front) }) else { return nil }
        return PropertiesBlock(lines: 0...last, range: layout.block, properties: layout.properties)
    }

    /// The tables in the text, whose lines are made `.table` lines: a line with a pipe, the delimiter row under it with as many
    /// cells, and the lines under those that have a pipe, up to a blank line or any other block. Not in code or frontmatter.
    private static func findTables(in lines: inout [PreviewLine], text: NSString) -> [TableBlock] {
        func line(_ i: Int) -> String { text.substring(with: lines[i].range) }
        func isPlain(_ i: Int) -> Bool { lines[i].kind == .paragraph }
        func hasPipe(_ i: Int) -> Bool { text.range(of: "|", range: lines[i].range).location != NSNotFound }   // most lines have none: no need to read them
        var tables: [TableBlock] = []
        var i = 0
        while i + 1 < lines.count {
            guard isPlain(i), isPlain(i + 1), hasPipe(i), hasPipe(i + 1), MarkdownTable.parse([line(i), line(i + 1)]) != nil else { i += 1; continue }
            var last = i + 1
            while last + 1 < lines.count, isPlain(last + 1), MarkdownTable.hasPipe(line(last + 1)) { last += 1 }
            guard let table = MarkdownTable.parse((i...last).map(line)) else { i += 1; continue }
            for j in i...last { let l = lines[j]; lines[j] = PreviewLine(range: l.range, kind: .table, indent: 0, markerStart: l.range.location, textStart: l.range.location) }
            tables.append(TableBlock(lines: i...last, range: NSRange(location: lines[i].range.location, length: NSMaxRange(lines[last].range) - lines[i].range.location), table: table))
            i = last + 1
        }
        return tables
    }

    static func foldableHeadings(in lines: [PreviewLine], of text: NSString) -> [FoldableHeading] {
        // lines with something on them, counted up to each line, to tell in one step whether a section has any
        var content = [0]
        for line in lines {
            let blank = (0..<line.range.length).allSatisfy { i in
                let c = text.character(at: line.range.location + i)
                return c == 0x20 || c == 0x09 || c == 0x0D
            }
            content.append(content.last! + (blank ? 0 : 1))
        }
        var seen: [String: Int] = [:]
        var headings: [FoldableHeading] = []
        var open: [Int] = []   // indexes into `headings` of the sections still running, outermost first
        func close(_ index: Int, at end: Int) {
            let h = headings[index]
            headings[index] = FoldableHeading(line: h.line, level: h.level, key: h.key, section: (h.line + 1)..<end, hasContent: content[end] - content[h.line + 1] > 0)
        }
        for (index, line) in lines.enumerated() {
            guard case .heading(let level) = line.kind else { continue }
            while let last = open.last, headings[last].level >= level { close(last, at: index); open.removeLast() }   // a heading ends the sections at its level or deeper
            let title = text.substring(with: NSRange(location: line.textStart, length: NSMaxRange(line.range) - line.textStart)).trimmingCharacters(in: .whitespaces)
            let base = "\(level)|\(title)"
            let occurrence = seen[base, default: 0]
            seen[base] = occurrence + 1
            open.append(headings.count)
            headings.append(FoldableHeading(line: index, level: level, key: "\(base)|\(occurrence)", section: 0..<0, hasContent: false))
        }
        for index in open { close(index, at: lines.count) }
        return headings
    }

    private static func classifyLines(_ chars: [UInt16], blocks: MarkdownBlocks) -> [PreviewLine] {
        let n = chars.count
        var lines: [PreviewLine] = []
        var fenceIndex = 0
        var start = 0
        while start <= n {
            var end = start
            while end < n, chars[end] != 0x0A { end += 1 }
            let range = NSRange(location: start, length: end - start)

            while fenceIndex < blocks.codeFences.count, NSMaxRange(blocks.codeFences[fenceIndex]) < start { fenceIndex += 1 }
            if let f = blocks.frontmatter, start <= NSMaxRange(f), start >= f.location {
                lines.append(PreviewLine(range: range, kind: .frontmatter, indent: 0, markerStart: start, textStart: start))
            } else if fenceIndex < blocks.codeFences.count, NSLocationInRange(start, blocks.codeFences[fenceIndex]) || (start == n && NSMaxRange(blocks.codeFences[fenceIndex]) == n && start > blocks.codeFences[fenceIndex].location) {
                let fence = blocks.codeFences[fenceIndex]
                let isOpener = start == fence.location
                let isCloser = !isOpener && NSMaxRange(range) == NSMaxRange(fence) && closes(chars, range, openedAt: fence.location)
                lines.append(PreviewLine(range: range, kind: isOpener || isCloser ? .fence : .code, indent: 0, markerStart: start, textStart: start))
            } else {
                lines.append(classify(chars, range))
            }
            if end >= n { break }
            start = end + 1
        }
        return lines
    }

    /// Whether `line` is the closing line of the code block opened at `opener`: only the opening fence's character, at
    /// least as many times (the same rule `MarkdownBlocks` uses to end the block).
    private static func closes(_ chars: [UInt16], _ line: NSRange, openedAt opener: Int) -> Bool {
        func run(from start: Int, to end: Int, of marker: UInt16? = nil) -> (marker: UInt16, count: Int, end: Int)? {
            var i = start
            while i < end, chars[i] == 0x20 || chars[i] == 0x09 { i += 1 }
            guard i < end, marker == nil ? (chars[i] == 0x60 || chars[i] == 0x7E) : chars[i] == marker else { return nil }
            let m = chars[i]; var count = 0
            while i < end, chars[i] == m { count += 1; i += 1 }
            return (m, count, i)
        }
        var openerEnd = opener
        while openerEnd < chars.count, chars[openerEnd] != 0x0A { openerEnd += 1 }
        guard let open = run(from: opener, to: openerEnd), let close = run(from: line.location, to: NSMaxRange(line), of: open.marker),
              close.count >= open.count else { return false }
        var i = close.end
        while i < NSMaxRange(line), chars[i] == 0x20 || chars[i] == 0x09 { i += 1 }
        return i == NSMaxRange(line)
    }

    private static func classify(_ chars: [UInt16], _ range: NSRange) -> PreviewLine {
        let end = NSMaxRange(range)
        func isBlankOrSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 }
        var i = range.location, columns = 0
        while i < end, isBlankOrSpace(chars[i]) { columns += chars[i] == 0x09 ? 4 : 1; i += 1 }
        func line(_ kind: PreviewLine.Kind, markerStart: Int? = nil, textStart: Int) -> PreviewLine {
            PreviewLine(range: range, kind: kind, indent: columns, markerStart: markerStart ?? i, textStart: textStart)
        }
        let plain = line(.paragraph, textStart: range.location)
        guard i < end else { return plain }

        let c = chars[i]
        if c == 0x2D || c == 0x2A || c == 0x5F {   // only these can start a rule; most lines skip the regex
            let lineString = String(decoding: chars[range.location..<end], as: UTF16.self)
            if rule.firstMatch(in: lineString, range: NSRange(location: 0, length: (lineString as NSString).length)) != nil {
                return line(.rule, textStart: range.location)
            }
        }
        func skipSpaces(_ from: Int) -> Int { var j = from; while j < end, isBlankOrSpace(chars[j]) { j += 1 }; return j }

        if c == 0x3E {   // > quote, possibly nested (> > text)
            var j = i, depth = 0
            while j < end, chars[j] == 0x3E { depth += 1; j += 1; if j < end, chars[j] == 0x20 { j += 1 } }
            return line(.quote(depth: depth), textStart: j)
        }
        if c == 0x23 {   // # heading: 1 to 6 hashes and then a space
            var j = i
            while j < end, chars[j] == 0x23 { j += 1 }
            if (1...6).contains(j - i), j < end, isBlankOrSpace(chars[j]) { return line(.heading(j - i), textStart: skipSpaces(j)) }
            return plain
        }
        if (c == 0x2D || c == 0x2A || c == 0x2B), i + 1 < end, chars[i + 1] == 0x20 {   // - * + bullet
            // `- [ ] ` and `- [x] ` are tasks
            if i + 5 < end, chars[i + 2] == 0x5B, chars[i + 4] == 0x5D, chars[i + 5] == 0x20,
               chars[i + 3] == 0x20 || chars[i + 3] == 0x78 || chars[i + 3] == 0x58 {
                return line(.task(checked: chars[i + 3] != 0x20), textStart: i + 6)
            }
            return line(.bullet, textStart: i + 2)
        }
        if c >= 0x30, c <= 0x39 {   // 1. or 1) ordered
            var j = i
            while j < end, chars[j] >= 0x30, chars[j] <= 0x39 { j += 1 }
            if (1...9).contains(j - i), j + 1 < end, chars[j] == 0x2E || chars[j] == 0x29, chars[j + 1] == 0x20 {
                return line(.ordered, textStart: j + 2)
            }
        }
        return plain
    }
}

nonisolated enum MarkdownLink {
    /// For a link written `[text](Folder/Note.md#Heading)`: the note or file it names in the workspace, to be followed like
    /// a wiki link. Nil for web and mail links (anything with a scheme) and for empty ones.
    static func workspaceTarget(_ href: String) -> (target: String, heading: String?)? {
        var h = href.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("<"), let close = h.firstIndex(of: ">") { h = String(h[h.index(after: h.startIndex)..<close]) }
        else if let title = h.range(of: " \"") { h = String(h[..<title.lowerBound]) }
        guard !h.isEmpty, h.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) == nil else { return nil }
        var target = h, heading: String?
        if let hash = h.firstIndex(of: "#") {
            target = String(h[..<hash])
            heading = String(h[h.index(after: hash)...]).removingPercentEncoding.flatMap { $0.isEmpty ? nil : $0 }
        }
        target = target.removingPercentEncoding ?? target
        return target.isEmpty && heading == nil ? nil : (target, heading)
    }
}
