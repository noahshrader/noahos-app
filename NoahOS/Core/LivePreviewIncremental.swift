import Foundation

// Parsing a note again after an edit without reading all of it. Every line of the model is read from that line alone, except where the text has a state that
// runs from line to line: a fenced code block, the frontmatter and a table. A blank line outside all three starts no state and ends none (a table ends at one),
// so the text between the blank line before an edit and the blank line after it can be read by itself, and the lines on either side of that are what they were,
// moved by what the edit added. The rest of the model (the headings, the code blocks, the diagrams) is made from the lines, as a parse does it.

private extension NSRange {
    func shifted(by delta: Int) -> NSRange { NSRange(location: location + delta, length: length) }
}

extension PreviewInline {
    func shifted(by delta: Int) -> PreviewInline { PreviewInline(kind: kind, range: range.shifted(by: delta), content: content.shifted(by: delta), elision: elision?.shifted(by: delta)) }
}

extension PreviewLine {
    func shifted(by delta: Int) -> PreviewLine {
        PreviewLine(range: range.shifted(by: delta), kind: kind, indent: indent, markerStart: markerStart + delta, textStart: textStart + delta, inlines: inlines.map { $0.shifted(by: delta) })
    }
}

extension LivePreviewModel {
    /// The model of `text`, which is the text of this model with one edit made: `edited` is what the edit wrote, as a range of `text`. What an edit changed
    /// is read again, and the rest is taken from this model; a text that cannot be taken apart that way (an edit among frontmatter that is not closed before
    /// it, or one that opens or closes a code block for the rest of the note) is parsed whole. Either way the result is what `parse(text)` makes.
    func reparsed(_ text: String, edited: NSRange) -> LivePreviewModel { spliced(text, edited: edited) ?? Self.parse(text) }

    /// `reparsed`, or nil where the text must be parsed whole.
    func spliced(_ text: String, edited: NSRange) -> LivePreviewModel? {
        let ns = text as NSString
        let delta = ns.length - endOffset
        let replacedLength = edited.length - delta     // what the edit took out of the old text
        let oldEnd = edited.location + replacedLength
        guard !lines.isEmpty, edited.location >= 0, replacedLength >= 0, oldEnd <= endOffset, NSMaxRange(edited) <= ns.length else { return nil }

        // A blank line is one that no state runs over. Those before the edit are where they were; those after it have moved.
        func isBlank(_ index: Int, shift: Int) -> Bool {
            let line = lines[index]
            guard line.kind == .paragraph else { return false }
            return (0..<line.range.length).allSatisfy { i in
                let c = ns.character(at: line.range.location + shift + i)
                return c == 0x20 || c == 0x09 || c == 0x0D
            }
        }
        let firstEdited = lineIndex(at: edited.location), lastEdited = lineIndex(at: oldEnd)
        var before = firstEdited - 1       // the blank line the text read again begins with, or none: it begins with the note
        while before >= 0, !isBlank(before, shift: 0) { before -= 1 }
        var after = lastEdited + 1         // the blank line it ends with, or none: it ends with the note
        while after < lines.count, !isBlank(after, shift: delta) { after += 1 }

        // Frontmatter is the one state read from the start, and a note whose frontmatter is not closed has no code blocks (`MarkdownBlocks.scan` reads none until it is), so an edit that
        // closes or opens it changes lines that are not in what is read again. Without a blank line above, what is read begins with the note: where it has, or had, such an opening line
        // (read as a rule while it is not closed) that is the case.
        if MarkdownBlocks.startsFrontmatter(ns) && (before < 0 || lines[0].kind != .frontmatter) { return nil }
        if before < 0, lines[0].kind == .frontmatter || lines[0].kind == .rule { return nil }

        let first = max(before, 0)
        let start = before >= 0 ? lines[before].range.location : 0
        let end = after < lines.count ? NSMaxRange(lines[after].range) + delta : ns.length
        let window = Self.parseLines(ns.substring(with: NSRange(location: start, length: end - start)), inCell: false)
        // the blank line it ends with is outside a code block there, as it is in the note: if not, the edit opened or closed one for what follows
        if after < lines.count, window.lines.last?.kind != .paragraph { return nil }

        let rest = after + 1      // the first line that is not read again
        var merged = Array(lines[..<first])
        merged.reserveCapacity(lines.count + window.lines.count)
        merged += window.lines.map { $0.shifted(by: start) }
        let lineDelta = merged.count - rest      // how far the lines after it have moved, in lines
        merged += delta == 0 ? Array(lines[min(rest, lines.count)...]) : lines[min(rest, lines.count)...].map { $0.shifted(by: delta) }
        guard let last = merged.last, NSMaxRange(last.range) == ns.length else { return nil }

        // a table lies between blank lines, so it is wholly before the text read again, in it, or after it
        let tables = self.tables.filter { $0.lines.upperBound < first }
            + window.tables.map { TableBlock(lines: ($0.lines.lowerBound + first)...($0.lines.upperBound + first), range: $0.range.shifted(by: start), table: $0.table) }
            + self.tables.filter { $0.lines.lowerBound >= rest }
                .map { TableBlock(lines: ($0.lines.lowerBound + lineDelta)...($0.lines.upperBound + lineDelta), range: $0.range.shifted(by: delta), table: $0.table) }
        // the properties are in the frontmatter, which is above the blank line or is what the text read again begins with
        let properties = before >= 0 ? self.properties : Self.propertiesBlock(frontmatter: window.frontmatter, in: window.lines, of: ns)
        return LivePreviewModel(lines: merged, headings: Self.foldableHeadings(in: merged, of: ns), tables: tables, properties: properties).findingDiagrams(in: ns)
    }
}
