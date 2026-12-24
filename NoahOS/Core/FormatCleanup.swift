import Foundation

/// "Clean Up Formatting": the plugin's formatter, ported. It makes a note's markdown tidy without changing what it says: stray blank
/// lines and trailing spaces go, headings are put on the levels the notes use (2, 4, 5, 6) without bold in them, `**Label**` lines
/// become headings, bullets are all `-`, lists lose indentation that is not nesting, HTML pasted from the web (aside, headings, lists,
/// links, tables, bold, italic, code) becomes markdown, and broken or wrapped tables are repaired. Frontmatter, fenced code,
/// `$$` maths and callouts are never touched (the frontmatter is the editor's own, `MarkdownBlocks`). Afterwards every line is compared with what
/// it was (headings, bullets, tasks, numbers, quotes by their kind, nesting and text), and if cleaning changed what any line is, the note is left as it was.
///
/// Apart from the safety check on `$`: the plugin put protected blocks back with a replacement string, in which `$$` meant `$`, and
/// numbered them alike for code and maths, so a note holding both mixed them up; either way the check refused the result and the note
/// was never cleaned. Here they are put back as they were and numbered apart.
nonisolated enum FormatCleanup {
    nonisolated enum Result: Equatable, Sendable {
        case cleaned(String)
        case unchanged
        /// Cleaning would have changed what a line is, so nothing is done.
        case declined
    }

    static func clean(_ raw: String) -> Result {
        let repaired = restoringSmartenedProperties(raw)
        let cleaned = conservative(repaired)
        if cleaned == raw { return .unchanged }
        return preservesContent(repaired, cleaned) ? .cleaned(cleaned) : .declined
    }

    /// What to tell the person when a note is left as it was because cleaning it would have changed what its lines are.
    static func declinedNotice(for noteID: String) -> String {
        "“\(displayName(of: noteID))” was left as it was: cleaning it up would have changed what its lines are."
    }

    static func displayName(of noteID: String) -> String { NotePath.title(of: noteID) }

    /// Cleans the note in the file (`NoteWriter.rewrite`), if it can be edited.
    static func cleanUp(fileAt url: URL) throws -> Result {
        var result = Result.unchanged
        try NoteWriter.rewrite(fileAt: url) { text in
            result = clean(text)
            if case .cleaned(let cleaned) = result { return cleaned }
            return nil
        }
        return result
    }

    // MARK: The cleaning

    private static func conservative(_ raw: String) -> String {
        var content = stripLeadingBlankLines(stripImportArtifacts(normalizeLineEndings(raw)))
        let ns = content as NSString
        let frontEnd = frontmatterEnd(content)
        let frontmatter = ns.substring(to: frontEnd)
        var body = ns.substring(from: frontEnd)

        let code = Protected(tag: "code", pattern: Pattern.codeFence), math = Protected(tag: "math", pattern: Pattern.mathBlock)
        let callouts = Protected(tag: "callout", pattern: Pattern.callout)
        let protected = [code, math, callouts]
        for kind in protected { body = kind.extract(from: body) }

        body = normalizeEmbeddedHtml(body)
        body = lines(of: body).map(trimEnd).joined(separator: "\n")
        body = normalizeTables(body)
        body = Pattern.blankRun.replace(body, with: "\n\n")
        body = normalizeEmphasisLabels(body)
        body = normalizeHeadingLevels(body)
        body = normalizeHeadingSpacing(body)
        body = normalizeBulletMarkers(body)
        body = normalizeBulletSpacing(body)
        body = normalizeListIndentation(lines(of: body), blockStart: isPlaceholder).joined(separator: "\n")

        for kind in protected.reversed() { body = kind.restore(in: body) }   // callouts, maths, code: the order they were taken out in, backwards
        body = normalizeHeadingSpacing(body)

        content = frontmatter.isEmpty ? body : frontmatter + stripLeadingBlankLines(body)
        return Pattern.trailingNewlines.replace(content, with: "\n")
    }

    /// True when every line is the same kind of line with the same text and nesting, as far as cleaning is allowed to change them.
    static func preservesContent(_ original: String, _ cleaned: String) -> Bool {
        comparableLines(original) == comparableLines(cleaned)
    }

    // MARK: Headings

    /// 1 and 2 are 2, 3 and 4 are 4, 5 is 5, and 6 is 6 under a 5 and otherwise 5.
    private static func normalizeHeadingLevels(_ body: String) -> String {
        var result = lines(of: body)
        var underH5 = false
        for index in result.indices {
            guard let match = Pattern.headingLine.first(in: result[index]) else { continue }
            let level: Int
            switch match[1].count {
            case 1, 2: level = 2; underH5 = false
            case 3, 4: level = 4; underH5 = false
            case 5: level = 5; underH5 = true
            default: level = underH5 ? 6 : 5; underH5 = true
            }
            result[index] = String(repeating: "#", count: level) + " " + headingText(match[2])
        }
        return result.joined(separator: "\n")
    }

    /// A line that is only `**Label**`, with prose or nothing after it, is a heading.
    private static func normalizeEmphasisLabels(_ body: String) -> String {
        var result = lines(of: body)
        for index in result.indices {
            guard let match = Pattern.emphasisLine.first(in: result[index]),
                  let next = result[(index + 1)...].first(where: { !trim($0).isEmpty }) else { continue }
            if Pattern.startsBlock.matches(next) { continue }
            result[index] = "#### " + headingText(match[1])
        }
        return result.joined(separator: "\n")
    }

    /// No blank line next to a heading.
    private static func normalizeHeadingSpacing(_ body: String) -> String {
        var result: [String] = []
        for line in lines(of: body) {
            let previous = result.last ?? "", beforeThat = result.count >= 2 ? result[result.count - 2] : ""
            if Pattern.headingStart.matches(line) {
                if previous.isEmpty && !beforeThat.isEmpty { result.removeLast() }
            } else if line.isEmpty && Pattern.headingStart.matches(previous) {
                continue
            }
            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    private static func headingText(_ text: String) -> String {
        var text = Pattern.headingBoldHtml.replace(text, with: "$1")
        text = Pattern.markdownBold.replace(text, with: "$1")
        text = Pattern.underscoreBold.replace(text, with: "$1")
        text = Pattern.headingTail.replace(trim(text), with: "")
        return Pattern.spaceRun.replace(text, with: " ")
    }

    // MARK: Lists

    private static func normalizeBulletMarkers(_ body: String) -> String {
        var result = lines(of: body)
        for index in result.indices {
            guard let match = Pattern.otherBullet.first(in: result[index]) else { continue }
            result[index] = match[1] + "- " + (result[index] as NSString).substring(from: match.end)
        }
        return result.joined(separator: "\n")
    }

    /// A list is its items with no blank lines between them, and one blank line after it before prose.
    private static func normalizeBulletSpacing(_ body: String) -> String {
        let all = lines(of: body)
        let isItem = ListStructure.analyze(all, blockStart: isPlaceholder).map { $0 != nil }

        var first: [String] = [], firstItems: [Bool] = []
        for (index, line) in all.enumerated() {
            let previous = first.last ?? "", beforeThat = first.count >= 2 ? first[first.count - 2] : ""
            if isItem[index] && !(firstItems.last ?? false) && previous.isEmpty && !trim(beforeThat).isEmpty {
                first.removeLast(); firstItems.removeLast()   // no blank line between prose and the list that follows
            }
            first.append(line); firstItems.append(isItem[index])
        }

        var second: [String] = [], secondItems: [Bool] = []
        for (index, line) in first.enumerated() {
            if line.isEmpty && (secondItems.last ?? false) {
                let next = index + 1 < first.count ? first[index + 1] : ""
                if (index + 1 < first.count && firstItems[index + 1]) || Pattern.headingStart.matches(next) { continue }   // none between items, nor before a heading
            }
            second.append(line); secondItems.append(firstItems[index])
        }

        var third: [String] = []
        for (index, line) in second.enumerated() {
            third.append(line)
            if secondItems[index] && index + 1 < second.count {
                let next = second[index + 1]
                if !trim(next).isEmpty && !secondItems[index + 1] && !Pattern.headingStart.matches(next) { third.append("") }
            }
        }
        return Pattern.blankRun.replace(third.joined(separator: "\n"), with: "\n\n")
    }

    /// Takes out indentation that is not nesting: a top-level item moves to the margin, and a nested item indented past its first
    /// sibling moves back to it. Indentation is only reduced, never past the parent's text, so no item changes parent.
    private static func normalizeListIndentation(_ all: [String], blockStart: (String) -> Bool = { _ in false }) -> [String] {
        var result = all
        var firstIndent: [String] = []
        for (index, position) in ListStructure.analyze(all, blockStart: blockStart).enumerated() {
            guard let position else { continue }
            if firstIndent.count > position.depth + 1 { firstIndent.removeLast(firstIndent.count - position.depth - 1) }
            while firstIndent.count < position.depth + 1 { firstIndent.append(position.indent) }
            let canonical = position.depth == 0 ? "" : firstIndent[position.depth]
            if ListStructure.columns(canonical) < position.column {
                result[index] = canonical + (all[index] as NSString).substring(from: (position.indent as NSString).length)
            }
        }
        return result
    }

    // MARK: Tables

    private static func normalizeTables(_ body: String) -> String {
        let all = lines(of: body)
        var result: [String] = []
        var index = 0
        while index < all.count {
            guard let table = repairedTable(in: all, from: index) else { result.append(all[index]); index += 1; continue }
            if let last = result.last, !trim(last).isEmpty { result.append("") }
            result += table.lines
            index = table.next
            while index < all.count && trim(all[index]).isEmpty { index += 1 }
        }
        return result.joined(separator: "\n")
    }

    private nonisolated struct TableBlock { var lines: [String]; var next: Int }
    private nonisolated struct TableRow { var cells: [String]; var next: Int; var lineCount: Int }
    private nonisolated enum Alignment { case plain, left, right, center }

    private static func repairedTable(in all: [String], from start: Int) -> TableBlock? {
        guard start + 1 < all.count, let first = tableRow(in: all, at: start), !first.cells.isEmpty, first.next < all.count,
              let alignments = separator(all[first.next]), alignments.count == first.cells.count else { return nil }

        var repaired = firstRowIsData(first)
            ? [format(syntheticHeader(first.cells.count)), format(alignments), format(first.cells)]
            : [format(first.cells), format(alignments)]
        var index = first.next + 1
        while index < all.count, let row = tableRow(in: all, at: index) {
            if row.cells.count != first.cells.count { return nil }
            repaired.append(format(row.cells))
            index = row.next
        }
        return TableBlock(lines: repaired, next: index)
    }

    /// A row that begins with a bar, and, while it does not end with one, the lines after it that can continue it.
    private static func tableRow(in all: [String], at start: Int) -> TableRow? {
        let first = trim(all[start])
        guard first.hasPrefix("|"), !Pattern.tableBoundary.matches(first) else { return nil }
        var candidate = first, next = start + 1
        while !candidate.hasSuffix("|"), next < all.count, canContinueRow(all[next]) {
            candidate += " " + trim(all[next])
            next += 1
        }
        return cells(of: candidate).map { TableRow(cells: $0, next: next, lineCount: next - start) }
    }

    private static func canContinueRow(_ line: String) -> Bool {
        let line = trim(line)
        return !line.hasPrefix("|") && !Pattern.rowBreak.matches(line)
    }

    private static func cells(of line: String) -> [String]? {
        let line = trim(line)
        guard line.hasPrefix("|"), line.hasSuffix("|") else { return nil }
        let inner = line.count > 1 ? String(line.dropFirst().dropLast()) : ""
        return inner.components(separatedBy: "|").map(trim)
    }

    private static func separator(_ line: String) -> [Alignment]? {
        guard let cells = cells(of: line), !cells.isEmpty else { return nil }
        var result: [Alignment] = []
        for cell in cells {
            guard Pattern.separatorCell.matches(cell) else { return nil }
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): result.append(.center)
            case (true, false): result.append(.left)
            case (false, true): result.append(.right)
            case (false, false): result.append(.plain)
            }
        }
        return result
    }

    /// A first row whose cells read as text, not as column names, is data under a header made up.
    private static func firstRowIsData(_ row: TableRow) -> Bool {
        row.lineCount > 1 || row.cells.dropFirst().contains(where: isDescriptive)
    }

    private static func isDescriptive(_ cell: String) -> Bool {
        let text = normalizeInline(cell)
        if text.isEmpty { return false }
        return Pattern.word.matches(in: text).count >= 8 || (text as NSString).length >= 60
            || Pattern.sentenceMark.matches(text) || Pattern.descriptiveWord.matches(text)
    }

    private static func syntheticHeader(_ count: Int) -> [String] {
        count == 2 ? ["Metric", "Description"] : (0..<count).map { "Column \($0 + 1)" }
    }

    private static func format(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }

    private static func format(_ alignments: [Alignment]) -> String {
        format(alignments.map { switch $0 { case .left: ":---"; case .right: "---:"; case .center: ":---:"; case .plain: "---" } })
    }

    // MARK: HTML

    /// HTML pasted into a note, as markdown. Indentation in front of markup is HTML source formatting; in front of anything else it is
    /// markdown structure (nested lists, continuations) and stays.
    private static func normalizeEmbeddedHtml(_ content: String) -> String {
        var result = Pattern.indentBeforeMarkup.replace(stripImportArtifacts(content), with: "")
        result = Pattern.htmlTable.replace(result) { table(from: $0[0]) ?? $0[0] }
        result = Pattern.htmlComment.replace(result, with: "\n")
        result = Pattern.htmlHeading.replace(result) { match in
            let text = normalizeInlineHtml(match[2])
            return text.isEmpty ? "\n" : "\n" + String(repeating: "#", count: Int(match[1]) ?? 1) + " " + text + "\n"
        }
        result = Pattern.htmlListItem.replace(result) { match in
            let text = normalizeInlineHtml(match[1])
            return text.isEmpty ? "\n" : "\n- " + text + "\n"
        }
        result = Pattern.htmlBreak.replace(result, with: "\n")
        result = Pattern.htmlBlockTag.replace(result, with: "\n")

        let tidy = lines(of: convertInlineHtml(result)).map { Pattern.onlyBars.matches($0) ? "" : trimEnd(collapseSpaces($0)) }
        let collapsed = tidy.enumerated().filter { !($0.element.isEmpty && $0.offset > 0 && tidy[$0.offset - 1].isEmpty) }.map(\.element)
        return Pattern.blankRun.replace(collapsed.joined(separator: "\n"), with: "\n\n")
    }

    /// Indentation and quote markers are structure; runs of spaces after them are what removed markup leaves behind.
    private static func collapseSpaces(_ line: String) -> String {
        let prefix = Pattern.structuralPrefix.first(in: line)?[0] ?? ""
        return prefix + Pattern.spaceRun2.replace((line as NSString).substring(from: (prefix as NSString).length), with: " ")
    }

    private static func normalizeInlineHtml(_ content: String) -> String {
        var text = convertInlineHtml(content)
        text = Pattern.spaceBeforeBreak.replace(text, with: "\n")
        text = Pattern.spaceAfterBreak.replace(text, with: "\n")
        return Pattern.spaceRun2.replace(text, with: " ")
    }

    private static func convertInlineHtml(_ content: String) -> String {
        var result = stripImportArtifacts(content)
        result = Pattern.htmlLink.replace(result) { match in
            let text = normalizeInlineHtml(match[3]), href = trim(HTMLEntities.decode(match[2]))
            if text.isEmpty { return href }
            return !href.isEmpty && href != text ? "[\(text)](\(href))" : text
        }
        result = Pattern.htmlBold.replace(result) { match in
            let text = normalizeInlineHtml(match[2])
            return text.isEmpty ? "" : "**\(text)**"
        }
        result = Pattern.htmlItalic.replace(result) { match in
            let text = normalizeInlineHtml(match[2])
            return text.isEmpty ? "" : "_\(text)_"
        }
        result = Pattern.htmlCode.replace(result) { match in
            let text = HTMLEntities.decode(trim(Pattern.htmlAnyTag.replace(match[1], with: "")))
            return text.isEmpty ? "" : "`\(text)`"
        }
        return normalizeLineEndings(HTMLEntities.decode(Pattern.htmlAnyTag.replace(result, with: "")))
    }

    private static func table(from html: String) -> String? {
        let rows: [[(tag: String, text: String)]] = Pattern.htmlRow.matches(in: html).compactMap { row in
            let cells = Pattern.htmlCell.matches(in: row[1]).map { (tag: $0[1].lowercased(), text: normalizeInlineHtml($0[2])) }
            return cells.isEmpty ? nil : cells
        }
        guard let first = rows.first else { return nil }
        let hasHeader = first.allSatisfy { $0.tag == "th" }
        let header = (hasHeader ? first.map(\.text) : syntheticHeader(first.count)).map { $0.isEmpty ? " " : $0 }
        var lines = [format(header), format(Array(repeating: Alignment.plain, count: header.count))]
        for row in hasHeader ? Array(rows.dropFirst()) : rows {
            var cells = row.map { $0.text.isEmpty ? " " : $0.text }
            while cells.count < header.count { cells.append(" ") }
            lines.append(format(Array(cells.prefix(header.count))))
        }
        return "\n" + lines.joined(separator: "\n") + "\n"
    }

    /// Pictures that imports put next to headings (`<img src="/icons/…">`) say nothing.
    private static func stripImportArtifacts(_ content: String) -> String { Pattern.importIcon.replace(content, with: " ") }

    // MARK: Comparing

    /// What each line is, as far as cleaning may not change it: blank lines are not lines, a bold label is a heading, a list item is
    /// its kind and nesting, and tables are compared without their separators (a header may be made up).
    private static func comparableLines(_ content: String) -> [String] {
        let all = lines(of: normalizeEmbeddedHtml(normalizeLineEndings(content)))
        let positions = ListStructure.analyze(all)
        var signatures: [String?] = []
        var index = 0
        while index < all.count {
            if let table = repairedTable(in: all, from: index) {
                signatures += ([table.lines[0]] + table.lines.dropFirst(2)).map { signature($0, depth: nil) }
                index = table.next
                continue
            }
            signatures.append(signature(all[index], depth: positions[index]?.depth))
            index += 1
        }
        return signatures.compactMap { $0 }
    }

    private static func signature(_ line: String, depth: Int?) -> String? {
        if trim(line).isEmpty { return nil }
        if let m = Pattern.emphasisLine.first(in: line) { return "heading:" + headingText(m[1]) }
        if let m = Pattern.headingAny.first(in: line) { return "heading:" + headingText(m[2]) }
        func nesting(_ indent: String) -> Int { depth ?? ListStructure.columns(indent) }
        if let m = Pattern.taskLine.first(in: line) {
            return "task:\(nesting(m[1])):\(m[2].lowercased() == "x" ? "checked" : "open"):\(normalizeInline(m[3]))"
        }
        if let m = Pattern.bulletLine.first(in: line) { return "unordered:\(nesting(m[1])):\(normalizeInline(m[2]))" }
        if let m = Pattern.numberedLine.first(in: line) { return "ordered:\(nesting(m[1])):\(normalizeInline(m[2]))" }
        if let m = Pattern.quoteLine.first(in: line) { return "blockquote:\(ListStructure.columns(m[1])):\(normalizeInline(m[2]))" }
        return "text:" + normalizeInline(line)
    }

    private static func normalizeInline(_ content: String) -> String {
        trim(Pattern.spaceRun.replace(normalizeEmbeddedHtml(stripImportArtifacts(content)), with: " "))
    }

    // MARK: Front matter, lines, protected blocks

    /// Where the frontmatter ends (UTF-16 offset, after its closing fence's line), 0 if the note has none. It is the frontmatter the editor shows as
    /// the note's properties (`MarkdownBlocks`, the one scan every reader of a note uses), so what is a property block there is never cleaned here,
    /// whatever its closing fence looks like (indented, `...`, with a line of dashes inside).
    private static func frontmatterEnd(_ text: String) -> Int {
        guard let front = MarkdownBlocks.scan(text).frontmatter else { return 0 }
        let ns = text as NSString
        let end = NSMaxRange(front)
        return end < ns.length && ns.character(at: end) == 0x0A ? end + 1 : end      // the text's line endings are `\n` by now
    }

    private static let straightQuotes: [Character: Character] = ["\u{201C}": "\"", "\u{201D}": "\"", "\u{2018}": "'", "\u{2019}": "'"]

    /// A note's properties after a smart-punctuation pass (Edit > Substitutions, a keyboard's smart dashes and quotes) rewrote them: the
    /// fences `---` are `—` and the quotes in the values are curly, so the block is no longer properties. Where a note opens with a line of
    /// one em dash, and a line of one closes a block of nothing but property lines (`key: value`, list items, indented lines), the fences
    /// are put back and the quotes in the block made straight, as the app writes them. Any other note is returned as it was.
    private static func restoringSmartenedProperties(_ raw: String) -> String {
        var rows = lines(of: normalizeLineEndings(raw))
        let bom = rows[0].hasPrefix("\u{FEFF}") ? "\u{FEFF}" : ""
        guard rows[0] == bom + "\u{2014}", let close = rows.indices.dropFirst().first(where: { rows[$0] == "\u{2014}" }), close > 1,
              Pattern.propertyKey.matches(in: rows[1]).count == 1,
              rows[1..<close].allSatisfy({ Pattern.propertyLine.matches(in: $0).count == 1 }) else { return raw }
        rows[0] = bom + "---"
        rows[close] = "---"
        for i in 1..<close { rows[i] = String(rows[i].map { straightQuotes[$0] ?? $0 }) }
        return rows.joined(separator: "\n")
    }

    private static func stripLeadingBlankLines(_ text: String) -> String { Pattern.leadingBlankLines.replace(text, with: "") }

    private static func normalizeLineEndings(_ text: String) -> String { Pattern.lineEnding.replace(text, with: "\n") }

    private static func lines(of text: String) -> [String] { text.components(separatedBy: "\n") }

    private static let sentinel = "NOAHOS_PROTECTED_BLOCK"
    private static func isPlaceholder(_ line: String) -> Bool { line.hasPrefix(sentinel) }

    /// Blocks that cleaning must not touch, taken out of the text for a placeholder line each and put back as they were.
    private nonisolated final class Protected {
        let tag: String, pattern: Pattern
        private var blocks: [String] = []
        init(tag: String, pattern: Pattern) { self.tag = tag; self.pattern = pattern }

        private func placeholder(_ n: Int) -> String { "\(FormatCleanup.sentinel)_\(tag)\(n)" }

        func extract(from body: String) -> String {
            pattern.replace(body) { match in
                blocks.append(match[0])
                return "\n" + placeholder(blocks.count - 1) + "\n"
            }
        }

        func restore(in body: String) -> String {
            var result = body
            for (n, block) in blocks.enumerated().reversed() {     // `…10` before `…1`
                let line = Pattern("\\n?" + NSRegularExpression.escapedPattern(for: placeholder(n)) + "\\n?")
                result = line.replace(result) { _ in "\n" + FormatCleanup.trimEnd(block) + "\n" }
            }
            return result
        }
    }
}

// MARK: - Lists

/// Where a line sits in a list, worked out the way CommonMark does: an item is a child only when it is indented to its parent's text,
/// so indentation short of that is not structure.
nonisolated enum ListStructure {
    struct Position { var depth: Int; var column: Int; var indent: String }

    /// Columns of indentation, a tab counting as four.
    static func columns(_ indent: String) -> Int { indent.replacingOccurrences(of: "\t", with: "    ").count }

    /// Each line's place if it is a list item, else nil. `blockStart` marks extra lines that end a list.
    static func analyze(_ lines: [String], blockStart: (String) -> Bool = { _ in false }) -> [Position?] {
        var positions: [Position?] = []
        var open: [Int] = []        // the column each open item's text starts at
        var previousBlank = false
        var fence: String?

        for line in lines {
            if let closing = fence {
                if FormatCleanup.trimStart(line).hasPrefix(closing) { fence = nil }
                positions.append(nil)
                continue
            }
            if FormatCleanup.trim(line).isEmpty { previousBlank = true; positions.append(nil); continue }

            let marker = Pattern.listItem.first(in: line)
            let indent = marker?[1] ?? Pattern.leadingSpace.first(in: line)?[0] ?? ""
            let column = columns(indent)
            // Outside a list, four columns is a code block. Inside one, an over-indented item is still an item.
            if let marker, !open.isEmpty || column < 4 {
                while let last = open.last, column < last { open.removeLast() }
                // Text starts after the marker's spaces, unless there are five or more: then it is one.
                let spacing = columns(marker[3])
                positions.append(Position(depth: open.count, column: column, indent: indent))
                open.append(column + (marker[2] as NSString).length + (1...4 ~= spacing ? spacing : 1))
            } else {
                let continues = open.last.map { column >= $0 } ?? false
                if !continues && (previousBlank || blockStart(line) || Pattern.blockStart.matches(line)) {
                    while let last = open.last, column < last { open.removeLast() }
                }
                positions.append(nil)
            }
            if let opener = Pattern.fence.first(in: line) { fence = opener[1] }
            previousBlank = false
        }
        return positions
    }
}

// MARK: - Entities

nonisolated enum HTMLEntities {
    private static let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "hellip": "…", "mdash": "—", "ndash": "–",
                                "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“"]

    static func decode(_ text: String) -> String {
        Pattern.entity.replace(text.replacingOccurrences(of: "\u{A0}", with: " ")) { match in
            let body = match[1]
            guard body.hasPrefix("#") else { return named[body.lowercased()] ?? match[0] }
            let hex = body.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
            let digits = body.dropFirst(hex ? 2 : 1).prefix { $0.isHexDigit && (hex || $0.isNumber) }     // as far as it reads as a number
            guard let code = UInt32(digits, radix: hex ? 16 : 10), code > 0, let scalar = Unicode.Scalar(code) else { return match[0] }
            return String(scalar)
        }
    }
}

// MARK: - Whitespace as the plugin counts it

nonisolated extension FormatCleanup {
    /// What JavaScript's `trim` takes off, which is a little more than `CharacterSet.whitespacesAndNewlines`: the byte-order mark, and
    /// not the next-line control.
    private static let whitespace: CharacterSet = {
        var set = CharacterSet(charactersIn: "\t\n\u{0B}\u{0C}\r \u{A0}\u{1680}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
        set.insert(charactersIn: "\u{2000}"..."\u{200A}")
        return set
    }()

    fileprivate static func trim(_ text: String) -> String { text.trimmingCharacters(in: whitespace) }

    fileprivate static func trimStart(_ text: String) -> String {
        String(text.unicodeScalars.drop { whitespace.contains($0) })
    }

    fileprivate static func trimEnd(_ text: String) -> String {
        var scalars = text.unicodeScalars
        while let last = scalars.last, whitespace.contains(last) { scalars.removeLast() }
        return String(scalars)
    }
}

// MARK: - Patterns

/// One regular expression, with the replacements the cleaning needs. Always matches as the plugin's did: `^` and `$` at line ends
/// where it says so, `.` not across a newline.
nonisolated private struct Pattern: Sendable {
    struct Match {
        let source: NSString
        let result: NSTextCheckingResult
        /// The group `i` (0 is all of it), empty when it took no part.
        subscript(i: Int) -> String {
            let range = result.range(at: i)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
        var end: Int { NSMaxRange(result.range) }
    }

    private let expression: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        expression = try! NSRegularExpression(pattern: pattern, options: options.union(.useUnixLineSeparators))
    }

    func matches(in text: String) -> [Match] {
        let ns = text as NSString
        return expression.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { Match(source: ns, result: $0) }
    }

    func first(in text: String) -> Match? {
        let ns = text as NSString
        return expression.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)).map { Match(source: ns, result: $0) }
    }

    func matches(_ text: String) -> Bool { first(in: text) != nil }

    /// Every match replaced by what `replacement` makes of it, which is put in as it is.
    func replace(_ text: String, _ replacement: (Match) -> String) -> String {
        var result = text as NSString
        for match in matches(in: text).reversed() {
            result = result.replacingCharacters(in: match.result.range, with: replacement(match)) as NSString
        }
        return result as String
    }

    /// Every match replaced by `template`, in which `$1` is a group.
    func replace(_ text: String, with template: String) -> String {
        expression.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    private static let tagStart = #"<\/?[a-zA-Z][a-zA-Z0-9-]*(?=[\s/>])"#     // a name ends at a space, "/" or ">", which keeps <https://…> out

    static let lineEnding = Pattern(#"\r\n?"#)
    static let leadingBlankLines = Pattern(#"^(?:[\s﻿]*\n)+"#)
    static let trailingNewlines = Pattern(#"\n+\z"#)
    static let blankRun = Pattern(#"\n{3,}"#)
    static let spaceRun = Pattern(#"[ \t]+"#)
    static let spaceRun2 = Pattern(#"[ \t]{2,}"#)
    static let word = Pattern(#"\S+"#)
    static let propertyKey = Pattern(#"^[\w-]+:"#)
    static let propertyLine = Pattern(#"^(?:[\w-]+:.*|[ \t]*-([ \t].*)?|[ \t]+\S.*|[ \t]*)$"#)

    static let codeFence = Pattern("^```[\\s\\S]*?^```", .anchorsMatchLines)
    static let mathBlock = Pattern(#"\$\$[\s\S]*?\$\$"#)
    static let callout = Pattern(#"^>\s*\[!(?:\w+)\][^\n]*(?:\n>\s[^\n]*)*"#, .anchorsMatchLines)

    static let importIcon = Pattern(#"[ \t]*<img\b[^>]*\bsrc=(["'])\/icons\/[^"']+\1[^>]*\/?>[ \t]*"#, .caseInsensitive)
    static let htmlComment = Pattern(#"<!--[\s\S]*?-->"#)
    static let htmlBlockTag = Pattern(#"<\/?(?:aside|section|article|div|main|header|footer|figure|figcaption|nav|details|summary|p)\b[^>]*>"#, .caseInsensitive)
    static let htmlBreak = Pattern(#"<br\s*\/?>"#, .caseInsensitive)
    static let htmlHeading = Pattern(#"<h([1-6])\b[^>]*>([\s\S]*?)<\/h\1>"#, .caseInsensitive)
    static let htmlListItem = Pattern(#"<li\b[^>]*>([\s\S]*?)<\/li>"#, .caseInsensitive)
    static let htmlLink = Pattern(#"<a\b[^>]*href=(["'])(.*?)\1[^>]*>([\s\S]*?)<\/a>"#, .caseInsensitive)
    static let htmlBold = Pattern(#"<(strong|b)\b[^>]*>([\s\S]*?)<\/\1>"#, .caseInsensitive)
    static let htmlItalic = Pattern(#"<(em|i)\b[^>]*>([\s\S]*?)<\/\1>"#, .caseInsensitive)
    static let htmlCode = Pattern(#"<code\b[^>]*>([\s\S]*?)<\/code>"#, .caseInsensitive)
    static let htmlAnyTag = Pattern(tagStart + "[^>]*>")
    static let htmlTable = Pattern(#"<table\b[^>]*>([\s\S]*?)<\/table>"#, .caseInsensitive)
    static let htmlRow = Pattern(#"<tr\b[^>]*>([\s\S]*?)<\/tr>"#, .caseInsensitive)
    static let htmlCell = Pattern(#"<(t[hd])\b[^>]*>([\s\S]*?)<\/t[hd]>"#, .caseInsensitive)
    static let indentBeforeMarkup = Pattern("^[ \\t]+(?=" + tagStart + "|<!--)", .anchorsMatchLines)
    static let structuralPrefix = Pattern(#"^[ \t]*(?:>[ \t]*)*"#)
    static let spaceBeforeBreak = Pattern(#"[ \t]+\n"#)
    static let spaceAfterBreak = Pattern(#"\n[ \t]+"#)
    static let onlyBars = Pattern(#"^\s*\|+\s*$"#)
    static let entity = Pattern(#"&(#x?[0-9a-f]+|[a-z][a-z0-9]*);"#, .caseInsensitive)

    static let headingLine = Pattern(#"^(#{1,6})\s+(.+)$"#)
    static let headingAny = Pattern(#"^\s*(#{1,6})\s+(.+)$"#)
    static let headingStart = Pattern(#"^#{1,6}\s"#)
    static let headingBoldHtml = Pattern(#"<(?:strong|b)\b[^>]*>([\s\S]*?)<\/(?:strong|b)>"#, .caseInsensitive)
    static let headingTail = Pattern(#"[:`]+\z"#)
    static let markdownBold = Pattern(#"\*\*(.+?)\*\*"#)
    static let underscoreBold = Pattern(#"__(.+?)__"#)
    static let emphasisLine = Pattern(#"^\s*\*\*(.+?)\*\*\s*$"#)
    /// What, coming after a `**Label**` line, keeps it from being a heading.
    static let startsBlock = Pattern(#"^(?:#{1,6}\s|\||[-*+]\s|\d+[.)]\s)"#)

    static let otherBullet = Pattern(#"^([\t ]*)([*+•–—])\s(?!\[[ x]?\])"#)
    static let taskLine = Pattern(#"^(\s*)-\s+\[([ xX])?\]\s+(.*)$"#)
    static let bulletLine = Pattern(#"^(\s*)[-*+•–—]\s+(.*)$"#)
    static let numberedLine = Pattern(#"^(\s*)\d+[.)]\s+(.*)$"#)
    static let quoteLine = Pattern(#"^(\s*)>\s?(.*)$"#)

    static let listItem = Pattern(#"^([ \t]*)([-*+•–—]|\d{1,9}[.)])([ \t]+|$)"#)
    static let leadingSpace = Pattern(#"^[ \t]*"#)
    static let fence = Pattern(#"^[ \t]*(`{3,}|~{3,})"#)
    static let blockStart = Pattern(#"^ {0,3}(?:#{1,6}(?:\s|$)|>|\||(?:[-*_] *){3,}$)"#)

    static let tableBoundary = Pattern(#"^(?:#{1,6}\s|[-*+]\s|\d+[.)]\s|>\s|```|\$\$|---$)"#)
    static let rowBreak = Pattern(#"^(?:#{1,6}\s|>\s|```|\$\$)"#)
    static let separatorCell = Pattern(#"^:?-{3,}:?$"#)
    static let sentenceMark = Pattern(#"[.!?]"#)
    static let descriptiveWord = Pattern(#"\b(?:Questions?|Measures?|Helps?|This is|There are)\b"#, .caseInsensitive)
}
