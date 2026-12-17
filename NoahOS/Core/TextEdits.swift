import Foundation

/// One targeted change to a note's text. The editor applies it as a single undoable replacement, so a formatting action
/// changes only the characters it has to. Ranges are UTF-16 (NSRange), `selection` is in the text *after* the edit.
nonisolated struct TextEdit: Equatable, Sendable {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    func applied(to text: String) -> String { (text as NSString).replacingCharacters(in: range, with: replacement) }
}

nonisolated enum Formatting {
    enum Inline: String, Sendable { case bold = "**", italic = "*", code = "`", strike = "~~" }

    // MARK: Inline markers

    /// Wraps the selection in the marker, or unwraps it if it is already wrapped (markers inside or just outside the selection).
    /// With no selection it inserts an empty pair with the caret between (or removes an empty pair the caret sits in).
    static func toggle(_ inline: Inline, in text: String, selection sel: NSRange) -> TextEdit {
        if let edit = unwrap(inline, in: text, selection: sel) { return edit }
        let ns = text as NSString
        let marker = inline.rawValue, m = (marker as NSString).length
        func slice(_ loc: Int, _ len: Int) -> String? { loc >= 0 && loc + len <= ns.length ? ns.substring(with: NSRange(location: loc, length: len)) : nil }
        // a single `*` must not match half of a `**` pair
        func lone(_ loc: Int) -> Bool { m > 1 || slice(loc, 1) != marker }
        let outside = slice(sel.location - m, m) == marker && slice(NSMaxRange(sel), m) == marker
            && lone(sel.location - m - 1) && lone(NSMaxRange(sel) + m)

        if sel.length == 0 {
            if outside { return TextEdit(range: NSRange(location: sel.location - m, length: 2 * m), replacement: "", selection: NSRange(location: sel.location - m, length: 0)) }
            return TextEdit(range: sel, replacement: marker + marker, selection: NSRange(location: sel.location + m, length: 0))
        }
        let selected = ns.substring(with: sel)
        let inner = String(selected.dropFirst(marker.count).dropLast(marker.count))
        // `**a** and **b**` starts and ends with the marker but is two spans: only a single span unwraps
        let inside = selected.utf16.count >= 2 * m && selected.hasPrefix(marker) && selected.hasSuffix(marker)
            && !inner.contains(marker) && (m > 1 || (selected.utf16.count >= 3 && !selected.hasPrefix(marker + marker)))
        if inside {
            return TextEdit(range: sel, replacement: inner, selection: NSRange(location: sel.location, length: (inner as NSString).length))
        }
        if outside {
            return TextEdit(range: NSRange(location: sel.location - m, length: sel.length + 2 * m), replacement: selected,
                            selection: NSRange(location: sel.location - m, length: sel.length))
        }
        return TextEdit(range: sel, replacement: marker + selected + marker, selection: NSRange(location: sel.location + m, length: sel.length))
    }

    /// The caret or selection is inside a span that already has this style: take the style off the whole span. Its markers
    /// are hidden, so this is how bold, italic, strike and code come off text that is not next to a marker.
    private static func unwrap(_ inline: Inline, in text: String, selection sel: NSRange) -> TextEdit? {
        let model = LivePreviewModel.parse(text)
        let line = model.lines[model.lineIndex(at: sel.location)]
        let kinds: [PreviewInline.Kind]
        switch inline {
        case .bold: kinds = [.bold, .boldItalic]
        case .italic: kinds = [.italic, .boldItalic]
        case .strike: kinds = [.strike]
        case .code: kinds = [.code]
        }
        guard let span = line.hiddenMarkerInlines.first(where: {
            kinds.contains($0.kind) && sel.location >= $0.content.location && NSMaxRange(sel) <= NSMaxRange($0.content)
        }) else { return nil }
        // `***x***` loses one of the two styles and keeps the other
        let keep = span.kind == .boldItalic ? (inline == .bold ? "*" : "**") : ""
        let body = (text as NSString).substring(with: span.content)
        let shift = span.leadingMarker.length - keep.utf16.count
        return TextEdit(range: span.range, replacement: keep + body + keep,
                        selection: NSRange(location: sel.location - shift, length: sel.length))
    }

    // MARK: Line prefixes (lists, checkboxes, headings)

    enum Prefix: Equatable, Sendable { case bullet, numbered, task, quote, heading(Int), body }

    /// Applies a list/checkbox/heading prefix to every line the selection touches, or removes it when they all already
    /// have it. Blank lines between the lines of a multi-line selection are left alone; a lone blank line (a caret on an
    /// empty line) is where the prefix starts. Returns nil when there is nothing to change.
    static func toggle(_ prefix: Prefix, in text: String, selection sel: NSRange) -> TextEdit? {
        let block = LineBlock(text, sel)
        let live = block.lines.count == 1 ? [0] : block.lines.indices.filter { !block.lines[$0].isBlank }
        guard !live.isEmpty else { return nil }
        let allSet = live.allSatisfy { block.lines[$0].has(prefix) }
        var newLines = block.lines.map(\.raw)
        var number = 1
        for i in live {
            let line = block.lines[i]
            newLines[i] = allSet ? line.withoutMarker : line.setting(prefix, number: number)
            number += 1
        }
        return block.edit(replacingWith: newLines, caretLine: block.caretLineIndex)
    }

    /// Flips `[ ]` and `[x]` on the task lines in the selection. Nil if none of them is a task.
    static func toggleChecked(in text: String, selection sel: NSRange) -> TextEdit? {
        let block = LineBlock(text, sel)
        var changed = false
        let newLines = block.lines.map { line -> String in
            guard case .task(let checked) = line.kind else { return line.raw }
            changed = true
            return line.indent + line.bullet + " [" + (checked ? " " : "x") + "] " + line.content
        }
        return changed ? block.edit(replacingWith: newLines, caretLine: block.caretLineIndex) : nil
    }

    /// The lines a selection touches, without the final line break. Markdown lines end at "\n" only: U+2028, U+0085 and the
    /// like are ordinary characters here, whereas `NSString.lineRange` would split on them and corrupt the edit.
    static func lineBounds(of sel: NSRange, in ns: NSString) -> NSRange {
        var start = min(sel.location, ns.length)
        while start > 0, ns.character(at: start - 1) != 0x0A { start -= 1 }
        var end = min(NSMaxRange(sel), ns.length)
        if sel.length > 0, end > start, ns.character(at: end - 1) == 0x0A { end -= 1 }   // a selection ending after a newline excludes the next line
        while end < ns.length, ns.character(at: end) != 0x0A { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    // MARK: Code block, link, list indentation

    // MARK: Embedded files

    /// Embeds of files (as paths in the vault), each on a line of its own, at `index`: a line break first unless it is at the start
    /// of a line, and one after unless it is at the end of one. The caret ends at the end of the last embed.
    static func insertingEmbeds(of paths: [String], in text: String, at index: Int) -> TextEdit {
        let ns = text as NSString
        let at = min(max(index, 0), ns.length)
        let before = at > 0 && ns.character(at: at - 1) != 0x0A ? "\n" : ""
        let after = at < ns.length && ns.character(at: at) != 0x0A ? "\n" : ""
        let embeds = paths.map { "![[\($0)]]" }.joined(separator: "\n")
        return TextEdit(range: NSRange(location: at, length: 0), replacement: before + embeds + after, selection: NSRange(location: at + (before + embeds).utf16.count, length: 0))
    }

    // MARK: Tables

    /// A new empty table (`rows` counts the header) on lines of its own where the caret is: after the line that has it, or on it
    /// if it is blank, with a blank line round it, as Markdown needs. The caret ends at the end of the table.
    static func insertingTable(rows: Int, columns: Int, in text: String, at index: Int) -> TextEdit {
        let ns = text as NSString
        let line = ns.lineRange(for: NSRange(location: min(max(index, 0), ns.length), length: 0))
        var content = line   // the line without its line break
        if content.length > 0, ns.character(at: NSMaxRange(content) - 1) == 0x0A { content.length -= 1 }
        func hasText(_ range: NSRange) -> Bool { !ns.substring(with: range).trimmingCharacters(in: .whitespaces).isEmpty }
        let table = MarkdownTable.blank(rows: rows, columns: columns).formatted()
        let hasNext = NSMaxRange(line) < ns.length
        if !hasText(content) {
            let textBefore = line.location > 0 && hasText(ns.lineRange(for: NSRange(location: line.location - 1, length: 0)))
            let textAfter = hasNext && hasText(ns.lineRange(for: NSRange(location: NSMaxRange(line), length: 0)))
            let replacement = (textBefore ? "\n" : "") + table + (textAfter || !hasNext ? "\n" : "")
            let end = content.location + replacement.utf16.count - (replacement.hasSuffix("\n") ? 1 : 0)
            return TextEdit(range: NSRange(location: content.location, length: 0), replacement: replacement, selection: NSRange(location: end, length: 0))
        }
        let replacement = "\n\n" + table + (hasNext ? "\n" : "")
        return TextEdit(range: NSRange(location: NSMaxRange(content), length: 0), replacement: replacement,
                        selection: NSRange(location: NSMaxRange(content) + 2 + table.utf16.count, length: 0))
    }

    /// A table written again as `table`, in the place of the one it was. The caret ends at the end of it.
    static func replacing(_ block: TableBlock, with table: MarkdownTable) -> TextEdit {
        let formatted = table.formatted()
        return TextEdit(range: block.range, replacement: formatted, selection: NSRange(location: block.range.location + formatted.utf16.count, length: 0))
    }

    // MARK: Title, code block, return key

    /// A blank line at the end of the note, to write on: what a click below the last line makes. Nil if the last line is empty
    /// already (which a note with no text, or one that ends with a line break, has).
    static func trailingBlankLine(in text: String) -> TextEdit? {
        let ns = text as NSString
        guard ns.length > 0, ns.character(at: ns.length - 1) != 0x0A else { return nil }
        return TextEdit(range: NSRange(location: ns.length, length: 0), replacement: "\n", selection: NSRange(location: ns.length + 1, length: 0))
    }

    /// Return at the end of the note's title: a new empty line at the top of the note, below its properties if it has any,
    /// with the caret on it. Nil for a note with no text, which already has an empty line to type on.
    static func lineBelowTitle(in text: String) -> TextEdit? {
        let ns = text as NSString
        guard ns.length > 0 else { return nil }
        guard let front = MarkdownBlocks.scan(text).frontmatter else {
            return TextEdit(range: NSRange(location: 0, length: 0), replacement: "\n", selection: NSRange(location: 0, length: 0))
        }
        let end = NSMaxRange(front)
        if end >= ns.length {   // the properties are the whole note: the new line follows them
            return TextEdit(range: NSRange(location: ns.length, length: 0), replacement: "\n\n", selection: NSRange(location: ns.length + 2, length: 0))
        }
        return TextEdit(range: NSRange(location: end + 1, length: 0), replacement: "\n", selection: NSRange(location: end + 1, length: 0))
    }

    /// Return in a code block. On the opening fence of a block that has nothing in it yet (the person has just typed
    /// the three backticks) it closes the block and puts the caret inside. Anywhere else in a code block it is an ordinary
    /// newline (code has blank lines too); the way out of a block is the arrow keys, see `LivePreviewModel.lineBelowCodeBlock`.
    private static func codeBlockReturn(_ block: CodeBlock, line i: Int, in model: LivePreviewModel, text ns: NSString, caret: Int) -> TextEdit? {
        let line = model.lines[i]
        if i == block.opener, block.closer == nil, caret == NSMaxRange(line.range),
           model.lines[(i + 1)...].allSatisfy({ ns.substring(with: $0.range).trimmingCharacters(in: .whitespaces).isEmpty }) {
            let rest = NSRange(location: caret, length: ns.length - caret)
            return TextEdit(range: rest, replacement: "\n\n```", selection: NSRange(location: caret + 1, length: 0))
        }
        return nil
    }

    /// Fences the lines the selection touches as a code block, or removes the fences when the selection is in one.
    static func toggleCodeBlock(in text: String, selection sel: NSRange) -> TextEdit? {
        let ns = text as NSString
        let model = LivePreviewModel.parse(text)
        if let block = model.codeBlock(containing: model.lineIndex(at: sel.location)) {
            let opener = model.lines[block.opener].range
            let inner: NSRange       // the lines between the fences, without the break after the opener or before the closer
            let end: Int
            if let closer = block.closer {
                let closerRange = model.lines[closer].range
                inner = NSRange(location: NSMaxRange(opener) + 1, length: max(closerRange.location - NSMaxRange(opener) - 2, 0))
                end = NSMaxRange(closerRange)
            } else {
                inner = NSRange(location: min(NSMaxRange(opener) + 1, ns.length), length: max(ns.length - NSMaxRange(opener) - 1, 0))
                end = ns.length
            }
            let body = ns.substring(with: inner)
            let whole = NSRange(location: opener.location, length: end - opener.location)
            return TextEdit(range: whole, replacement: body, selection: NSRange(location: opener.location, length: (body as NSString).length))
        }
        let lines = lineBounds(of: sel, in: ns)
        let body = ns.substring(with: lines)
        return TextEdit(range: lines, replacement: "```\n" + body + "\n```",
                        selection: NSRange(location: lines.location + 4, length: (body as NSString).length))
    }

    /// `[selection]()` with the caret where the address goes, or `[]()` with the caret in the brackets. A selected
    /// address becomes the target of an empty text.
    static func link(in text: String, selection sel: NSRange) -> TextEdit {
        let selected = (text as NSString).substring(with: sel)
        if selected.hasPrefix("http://") || selected.hasPrefix("https://") {
            return TextEdit(range: sel, replacement: "[](\(selected))", selection: NSRange(location: sel.location + 1, length: 0))
        }
        let length = (selected as NSString).length
        return TextEdit(range: sel, replacement: "[\(selected)]()",
                        selection: NSRange(location: sel.location + (length == 0 ? 1 : length + 3), length: 0))
    }

    /// Tab and Shift-Tab on list items: one more (or one less) level of indentation on each list line in the selection.
    /// Nil when the selection has no list line, so the key keeps its ordinary meaning.
    static func indent(_ direction: IndentDirection, in text: String, selection sel: NSRange) -> TextEdit? {
        let block = LineBlock(text, sel)
        var changed = false
        let newLines = block.lines.map { line -> String in
            switch line.kind {
            case .bullet, .task, .numbered: break
            default: return line.raw
            }
            switch direction {
            case .deeper:
                changed = true
                return "\t" + line.raw
            case .shallower:
                if line.raw.hasPrefix("\t") { changed = true; return String(line.raw.dropFirst()) }
                let spaces = line.raw.prefix { $0 == " " }.count
                guard spaces > 0 else { return line.raw }
                changed = true
                return String(line.raw.dropFirst(min(spaces, 4)))
            }
        }
        return changed ? block.edit(replacingWith: newLines, caretLine: block.caretLineIndex) : nil
    }

    enum IndentDirection: Sendable { case deeper, shallower }

    // MARK: Return key

    /// What Return should do on a list line: continue the list (same bullet, `[ ]` for tasks, next number) or, on an empty
    /// item, end the list. Nil means "not a list line / caret inside the marker": let the editor insert a plain newline.
    static func returnKey(in text: String, caret: Int) -> TextEdit? {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        let lineRange = Formatting.lineBounds(of: NSRange(location: caret, length: 0), in: ns)
        let line = Line(ns.substring(with: lineRange))
        let markerEnd = lineRange.location + (line.indent + line.markerText).utf16.count
        let model = LivePreviewModel.parse(text)
        let lineIndex = model.lineIndex(at: caret)
        if let block = model.codeBlock(containing: lineIndex) { return codeBlockReturn(block, line: lineIndex, in: model, text: ns, caret: caret) }   // code is not a list: no marker to continue
        if case .heading = line.kind, caret == markerEnd, !line.content.isEmpty {
            // Return at the start of a heading pushes it down, `## ` and all, and leaves a blank line above (the caret is after the
            // hidden `## `, and a newline there would leave the marker above and the text below it as plain text)
            return TextEdit(range: NSRange(location: lineRange.location, length: 0), replacement: "\n", selection: NSRange(location: caret + 1, length: 0))
        }
        guard !line.nextMarker.isEmpty, caret >= markerEnd else { return nil }   // plain and heading lines: default newline
        if line.content.trimmingCharacters(in: .whitespaces).isEmpty && caret == lineRange.location + line.raw.utf16.count {
            return TextEdit(range: NSRange(location: lineRange.location, length: line.raw.utf16.count), replacement: "",
                            selection: NSRange(location: lineRange.location, length: 0))
        }
        let insert = "\n" + line.indent + line.nextMarker
        return TextEdit(range: NSRange(location: caret, length: 0), replacement: insert,
                        selection: NSRange(location: caret + insert.utf16.count, length: 0))
    }
}

// MARK: - Line model

nonisolated private struct Line {
    enum Kind: Equatable { case plain, bullet, task(checked: Bool), numbered(Int, String), heading(Int), quote }
    let raw: String
    let indent: String
    let kind: Kind
    let content: String          // text after the marker
    let bullet: String           // `-`, `*` or `+` as the user wrote it (`-` for lines that are not lists)

    private static let pattern = try! NSRegularExpression(
        pattern: #"^([ \t]*)(?:([-*+]) \[([ xX])\] |([-*+]) |(\d{1,9})([.)]) |(#{1,6}) |(> ?))?(.*)$"#,
        options: .dotMatchesLineSeparators)

    init(_ raw: String) {
        self.raw = raw
        let ns = raw as NSString
        guard let m = Self.pattern.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else {
            indent = ""; kind = .plain; content = raw; bullet = "-"; return
        }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        indent = group(1) ?? ""
        content = group(9) ?? ""
        bullet = group(2) ?? group(4) ?? "-"
        if let box = group(3) { kind = .task(checked: box != " ") }
        else if group(4) != nil { kind = .bullet }
        else if let n = group(5), let d = group(6) { kind = .numbered(Int(n) ?? 1, d) }
        else if let h = group(7) { kind = .heading(h.count) }
        else if group(8) != nil { kind = .quote }
        else { kind = .plain }
    }

    var isBlank: Bool { raw.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The marker as written, including its trailing space (the checkbox's state is normalized to what it means).
    var markerText: String {
        switch kind {
        case .plain: ""
        case .bullet: bullet + " "
        case .task(let checked): bullet + " [" + (checked ? "x" : " ") + "] "
        case .numbered(let n, let d): "\(n)\(d) "
        case .heading(let l): String(repeating: "#", count: l) + " "
        case .quote: "> "
        }
    }

    var nextMarker: String {
        switch kind {
        case .plain, .heading: ""
        case .quote: "> "
        case .bullet: bullet + " "
        case .task: bullet + " [ ] "
        case .numbered(let n, let d): "\(n + 1)\(d) "
        }
    }

    func has(_ p: Formatting.Prefix) -> Bool {
        switch (p, kind) {
        case (.bullet, .bullet), (.task, .task), (.numbered, .numbered), (.quote, .quote), (.body, .plain): true
        case (.heading(let a), .heading(let b)): a == b
        default: false
        }
    }

    var withoutMarker: String { indent + content }

    func setting(_ p: Formatting.Prefix, number: Int) -> String {
        switch p {
        case .bullet:
            if case .bullet = kind { return raw }            // already a bullet: keep the user's marker character
            if case .task = kind { return indent + bullet + " " + content }
            return indent + "- " + content
        case .numbered: return indent + "\(number). " + content
        case .task:
            if case .task = kind { return raw }   // keep the box state of lines that are already tasks
            return indent + (kind == .bullet ? bullet : "-") + " [ ] " + content
        case .heading(let level): return String(repeating: "#", count: level) + " " + content
        case .quote: return indent + "> " + content
        case .body: return indent + content
        }
    }
}

/// The whole lines a selection touches, and how to turn a rewrite of them into the smallest possible edit.
nonisolated private struct LineBlock {
    let range: NSRange           // covers the lines, without the final line break
    let lines: [Line]
    let selection: NSRange
    let caretLineIndex: Int?     // set only when the selection is a bare caret

    init(_ text: String, _ sel: NSRange) {
        let ns = text as NSString
        let r = Formatting.lineBounds(of: sel, in: ns)
        range = r
        selection = sel
        lines = ns.substring(with: r).split(separator: "\n", omittingEmptySubsequences: false).map { Line(String($0)) }
        if sel.length == 0 {
            var offset = r.location, idx = 0
            for (i, l) in lines.enumerated() { if sel.location <= offset + l.raw.utf16.count { idx = i; break }; offset += l.raw.utf16.count + 1; idx = i }
            caretLineIndex = idx
        } else { caretLineIndex = nil }
    }

    func edit(replacingWith newLines: [String], caretLine: Int?) -> TextEdit? {
        let old = lines.map(\.raw).joined(separator: "\n"), new = newLines.joined(separator: "\n")
        guard old != new else { return nil }
        let a = Array(old.utf16), b = Array(new.utf16)
        var p = 0; while p < min(a.count, b.count), a[p] == b[p] { p += 1 }
        var s = 0; while s < min(a.count, b.count) - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        // never cut a surrogate pair in half
        if p > 0, UTF16.isLeadSurrogate(a[p - 1]) { p -= 1 }
        if s > 0, UTF16.isTrailSurrogate(a[a.count - s]) { s -= 1 }
        let editRange = NSRange(location: range.location + p, length: a.count - p - s)
        let replacement = String(decoding: b[p..<(b.count - s)], as: UTF16.self)

        let after: NSRange
        if let i = caretLine {
            // keep the caret on its line, moved by however much the line's marker grew or shrank
            let delta = newLines[i].utf16.count - lines[i].raw.utf16.count
            let lineStart = range.location + lines[..<i].reduce(0) { $0 + $1.raw.utf16.count + 1 }
            let lineEnd = lineStart + newLines[i].utf16.count
            after = NSRange(location: min(max(selection.location + delta, lineStart), lineEnd), length: 0)
        } else {
            after = NSRange(location: range.location, length: (new as NSString).length)
        }
        return TextEdit(range: editRange, replacement: replacement, selection: after)
    }
}
