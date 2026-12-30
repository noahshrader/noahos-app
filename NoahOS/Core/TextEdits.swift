import Foundation

/// One targeted change to a note's text. The editor applies it as a single undoable replacement, so a formatting action
/// changes only the characters it has to. Ranges are UTF-16 (NSRange), `selection` is in the text *after* the edit.
nonisolated struct TextEdit: Equatable, Sendable {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    func applied(to text: String) -> String { (text as NSString).replacingCharacters(in: range, with: replacement) }
}

extension TextEdit {
    /// The one replacement, as small as it can be, that makes `old` into `new`; nil if they are the same. `selection` is a selection
    /// of `old`, and the edit's is where it is after: moved by what was changed before it, and, if it was inside what changed, at the
    /// same distance into the new text, as far as that reaches. Never cuts a surrogate pair in two.
    static func diff(from old: String, to new: String, keeping selection: NSRange) -> TextEdit? {
        let before = Array(old.utf16), after = Array(new.utf16)
        var start = 0
        while start < min(before.count, after.count), before[start] == after[start] { start += 1 }
        var tail = 0
        while tail < min(before.count, after.count) - start, before[before.count - 1 - tail] == after[after.count - 1 - tail] { tail += 1 }
        if start == before.count && start == after.count { return nil }
        if start > 0, UTF16.isLeadSurrogate(before[start - 1]) { start -= 1; tail = min(tail, min(before.count, after.count) - start) }
        if tail > 0, UTF16.isTrailSurrogate(before[before.count - tail]) { tail -= 1 }

        let removed = NSRange(location: start, length: before.count - tail - start)
        let replacement = String(decoding: after[start..<(after.count - tail)], as: UTF16.self)
        let growth = after.count - before.count
        func moved(_ x: Int) -> Int {
            if x <= start { return x }
            if x >= NSMaxRange(removed) { return x + growth }
            return start + min(x - start, (replacement as NSString).length)
        }
        let location = moved(selection.location)
        return TextEdit(range: removed, replacement: replacement, selection: NSRange(location: location, length: max(0, moved(NSMaxRange(selection)) - location)))
    }
}

/// Bold, italic, strike or code asked for at an empty caret, before anything is typed in them, and typing in them after. `location` is the
/// caret; once typing has begun, `closing` is the length of the markers that close the span (just before the caret, or before the
/// `spaces` of whitespace typed after them).
nonisolated struct PendingStyle: Equatable, Sendable {
    var styles: Set<Formatting.Inline> = []
    var location = 0
    var closing = 0
    var spaces = 0
}

nonisolated enum Formatting {
    enum Inline: String, Sendable, Hashable { case bold = "**", italic = "*", code = "`", strike = "~~" }

    // MARK: Inline markers

    /// Wraps the selection in the marker, or unwraps it if it is already wrapped (markers inside or just outside the selection).
    /// With no selection it inserts an empty pair with the caret between (or removes an empty pair the caret sits in).
    ///
    /// Only the text of a line is styled, never what is not text (a quote's `>`, a list's marker, a heading's `#`s, the line break): a selection of
    /// several lines is styled a line at a time, as Markdown has no span across blocks, and wraps those that are not styled yet if only some are.
    static func toggle(_ inline: Inline, in text: String, selection sel: NSRange) -> TextEdit {
        let model = LivePreviewModel.parse(text)      // once, not for each line
        guard sel.length > 0 else { return toggleSpan(inline, in: text, selection: sel, model: model) }
        let edits = textRanges(in: text, selection: sel).map { toggleLine(inline, in: text, selection: $0, model: model) }
        guard !edits.isEmpty else { return TextEdit(range: NSRange(location: sel.location, length: 0), replacement: "", selection: sel) }
        let adding = edits.filter { !$0.removes }
        let chosen = (adding.isEmpty ? edits : adding).map(\.edit)      // every line has the style: it comes off them all
        return combined(chosen, in: text as NSString)
    }

    /// One line's part of a selection: its edit, and whether that takes the style off (the line had it all) and does not put it on.
    private static func toggleLine(_ inline: Inline, in text: String, selection sel: NSRange, model: LivePreviewModel) -> (edit: TextEdit, removes: Bool) {
        if let restyled = restyle(inline, in: text, selection: sel, model: model) { return restyled }
        let edit = toggleSpan(inline, in: text, selection: sel, model: model)
        return (edit, edit.replacement.utf16.count <= edit.range.length)
    }

    /// The text of each line the selection touches, where it is selected: after the line's marker and indentation, without the spaces at its ends, and
    /// not a line with nothing in it, or a fence of a code block.
    private static func textRanges(in text: String, selection sel: NSRange) -> [NSRange] {
        let ns = text as NSString
        var ranges: [NSRange] = []
        var location = ns.lineRange(for: NSRange(location: sel.location, length: 0)).location
        while location < NSMaxRange(sel) {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(lineRange) }
            let raw = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
            guard !raw.hasPrefix("```") else { continue }
            let line = Line(raw)
            let start = max(lineRange.location + (raw as NSString).length - (line.content as NSString).length, sel.location)
            var end = min(lineRange.location + (raw as NSString).length, NSMaxRange(sel))
            var from = start
            while from < end, isSpace(ns.character(at: from)) { from += 1 }
            while end > from, isSpace(ns.character(at: end - 1)) { end -= 1 }
            if end > from { ranges.append(NSRange(location: from, length: end - from)) }
        }
        return ranges
    }

    private static func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 }

    /// The edits (at least one), which are of different lines and so apart, as the one edit from the first's start to the last's end, with the selection from the first's to the last's.
    private static func combined(_ edits: [TextEdit], in ns: NSString) -> TextEdit {
        guard edits.count > 1, let first = edits.first, let last = edits.last else { return edits[0] }
        let window = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        var replacement = "", at = window.location, shift = 0
        for (index, edit) in edits.enumerated() {
            replacement += ns.substring(with: NSRange(location: at, length: edit.range.location - at)) + edit.replacement
            at = NSMaxRange(edit.range)
            if index < edits.count - 1 { shift += edit.replacement.utf16.count - edit.range.length }      // what the edits before the last add to where it is
        }
        let end = NSMaxRange(last.selection) + shift
        return TextEdit(range: window, replacement: replacement, selection: NSRange(location: first.selection.location, length: end - first.selection.location))
    }

    /// One span of a line: wrapped in the marker, or unwrapped if it already is.
    private static func toggleSpan(_ inline: Inline, in text: String, selection sel: NSRange, model: LivePreviewModel) -> TextEdit {
        if let edit = unwrap(inline, in: text, selection: sel, model: model) { return edit }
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

    /// A selection that is, or reaches into, spans that already have the style (`**a** and b`, a whole line of which part is bold), or holds a marker that pairs with nothing
    /// (`Town** is`, as pasted text has them): the style comes off if all of the selection has it, and is on all of it if not, and the markers in it are taken out either way, so that
    /// none is left inside another pair or half of one (`**Town** is … leave.**`, a new pair that finds the stray one and leaves its own end alone, which the next press of the key makes worse).
    /// A span the selection only touches is taken whole. Nil with neither a span of the style nor a stray marker in the selection.
    private static func restyle(_ inline: Inline, in text: String, selection sel: NSRange, model: LivePreviewModel) -> (edit: TextEdit, removes: Bool)? {
        let ns = text as NSString
        let line = model.lines[model.lineIndex(at: sel.location)]
        switch line.kind {
        case .code, .table, .frontmatter: return nil      // text that is not styled in the note's way: left to the plain wrap
        default: break
        }
        let kinds = kinds(of: inline)
        let spans = line.hiddenMarkerInlines.filter { kinds.contains($0.kind) && NSIntersectionRange($0.range, sel).length > 0 }
        let strays = strayMarkers(of: inline, in: ns, selection: sel, line: line)
        // what comes out of the text: a span's markers (a `***x***` loses one of the two styles and keeps the other), and a stray marker whole
        let removals: [(range: NSRange, replacement: String)] = (spans.map { span in
            let keep = span.kind == .boldItalic ? (inline == .bold ? "*" : "**") : ""
            return (span.range, keep + ns.substring(with: span.content) + keep)
        } + strays.map { ($0, "") }).sorted { $0.range.location < $1.range.location }
        guard let first = removals.first, let last = removals.last else { return nil }
        let start = min(sel.location, first.range.location), end = max(NSMaxRange(sel), NSMaxRange(last.range))
        // all of it has the style when every character of the selection that is not a space is in a span (a stray marker is nothing)
        let isStyled = !spans.isEmpty && (sel.location..<NSMaxRange(sel)).allSatisfy { at in
            isSpace(ns.character(at: at)) || removals.contains { NSLocationInRange(at, $0.range) }
        }
        var body = "", at = start
        for removal in removals {
            body += ns.substring(with: NSRange(location: at, length: removal.range.location - at)) + removal.replacement
            at = NSMaxRange(removal.range)
        }
        body += ns.substring(with: NSRange(location: at, length: end - at))
        let marker = inline.rawValue, m = (marker as NSString).length, length = (body as NSString).length
        let edit = isStyled
            ? TextEdit(range: NSRange(location: start, length: end - start), replacement: body, selection: NSRange(location: start, length: length))
            : TextEdit(range: NSRange(location: start, length: end - start), replacement: marker + body + marker, selection: NSRange(location: start + m, length: length))
        return (edit, isStyled)
    }

    /// The markers of a style in the selection that pair with nothing, as ChatGPT leaves them (`Who's In Town** is`), or as pressing the key on them once left them (`leave.****`): a run
    /// of pairs of `*` or `~` with a space (or the line's end) on one side and text on the other, which is no span, so is shown as it is. Only for bold and strike, whose pair is not
    /// otherwise written in text; not in a span's own markers, nor in code, a link or anything else the line has made of the text.
    private static func strayMarkers(of inline: Inline, in ns: NSString, selection sel: NSRange, line: PreviewLine) -> [NSRange] {
        guard inline == .bold || inline == .strike, let char = inline.rawValue.utf16.first else { return [] }
        func isBreak(_ at: Int) -> Bool { at < 0 || at >= ns.length || isSpace(ns.character(at: at)) || ns.character(at: at) == 0x0A || ns.character(at: at) == 0x0D }
        var found: [NSRange] = []
        var at = sel.location
        while at < NSMaxRange(sel) {
            guard ns.character(at: at) == char else { at += 1; continue }
            var end = at
            while end < ns.length, ns.character(at: end) == char { end += 1 }
            defer { at = end }
            let run = NSRange(location: at, length: end - at)
            guard run.length % inline.rawValue.utf16.count == 0, NSMaxRange(run) <= NSMaxRange(sel),
                  isBreak(run.location - 1) != isBreak(end),      // text on one side only
                  !line.inlines.contains(where: { NSIntersectionRange($0.range, run).length > 0 }) else { continue }
            found.append(run)
        }
        return found
    }

    private static func kinds(of inline: Inline) -> [PreviewInline.Kind] {
        switch inline {
        case .bold: [.bold, .boldItalic]
        case .italic: [.italic, .boldItalic]
        case .strike: [.strike]
        case .code: [.code]
        }
    }

    /// Whether `toggle` with this caret would only put an empty pair of markers in the text, which is not a styled span and so would
    /// show as Markdown. The editor does not write it: the style is kept pending, and written round what is typed first.
    static func startsStyle(_ inline: Inline, in text: String, selection sel: NSRange) -> Bool {
        guard sel.length == 0 else { return false }
        let edit = toggle(inline, in: text, selection: sel)
        return edit.range == sel && edit.replacement == inline.rawValue + inline.rawValue
    }

    /// The styles that are written round the same text, outermost first, so that bold and italic make `***text***`.
    private static let nesting: [Inline] = [.strike, .bold, .italic, .code]

    /// What typing `typed` does under styles asked for at an empty caret (`PendingStyle`): the edit, and what is pending after it. Nil if
    /// it is not for this (it has a line break, or the text round the caret is not as the style left it), and then it is typed as it is.
    ///
    /// The first thing typed is written with the styles' markers round it. What is typed after it goes inside the markers, which are
    /// just before the caret (a caret at the end of a span rests after its hidden markers, never before them). Whitespace is the
    /// exception, since Markdown does not close a span after a space: it is written after the markers, and the markers move past it
    /// when more is typed, so that it is one span, `**two words**`, and no Markdown shows in between.
    static func typing(_ typed: String, under pending: PendingStyle, in text: String) -> (edit: TextEdit, pending: PendingStyle)? {
        guard !pending.styles.isEmpty, !typed.isEmpty, !typed.contains(where: \.isNewline) else { return nil }
        func length(_ string: some StringProtocol) -> Int { (String(string) as NSString).length }
        func result(replacing range: NSRange, with replacement: String, _ after: PendingStyle) -> (edit: TextEdit, pending: PendingStyle) {
            var after = after
            after.location = range.location + length(replacement)
            return (TextEdit(range: range, replacement: replacement, selection: NSRange(location: after.location, length: 0)), after)
        }
        let caret = NSRange(location: pending.location, length: 0)
        let leading = typed.prefix(while: \.isWhitespace), rest = typed.dropFirst(leading.count)
        guard !rest.isEmpty else {   // only whitespace: nothing to style yet, and nothing to end a span with
            var after = pending
            if pending.closing > 0 { after.spaces += length(typed) }
            return result(replacing: caret, with: typed, after)
        }
        let trailing = String(rest.reversed().prefix(while: \.isWhitespace).reversed())
        let body = rest.dropLast(trailing.count)
        let ordered = nesting.filter(pending.styles.contains)
        let open = ordered.map(\.rawValue).joined(), close = ordered.reversed().map(\.rawValue).joined()
        var after = pending
        after.spaces = length(trailing)

        guard pending.closing > 0 else {   // the first thing typed
            after.closing = length(close)
            return result(replacing: caret, with: leading + open + body + close + trailing, after)
        }
        // more typed in a span: the markers, and the whitespace after them, come after it
        let range = NSRange(location: pending.location - pending.closing - pending.spaces, length: pending.closing + pending.spaces)
        guard range.location >= 0, NSMaxRange(range) <= (text as NSString).length else { return nil }
        let was = (text as NSString).substring(with: range)
        guard was.hasPrefix(close), was.dropFirst(close.count).allSatisfy(\.isWhitespace) else { return nil }
        return result(replacing: range, with: was.dropFirst(close.count) + leading + body + close + trailing, after)
    }

    /// The caret or selection is inside a span that already has this style: take the style off the whole span. Its markers
    /// are hidden, so this is how bold, italic, strike and code come off text that is not next to a marker.
    private static func unwrap(_ inline: Inline, in text: String, selection sel: NSRange, model: LivePreviewModel) -> TextEdit? {
        let line = model.lines[model.lineIndex(at: sel.location)]
        let kinds = kinds(of: inline)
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

    /// Embeds of files (as paths in the workspace), each on a line of its own, at `index`: a line break first unless it is at the start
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

    /// Backspace at the start of the note's text (`textStart`: below its properties, if it has any), which goes up to the title: an
    /// empty first line, or a heading with nothing written in it, is taken away first, so that the caret does not leave a blank line behind. Nil if there is none.
    static func removingEmptyLineBelowTitle(in text: String, textStart: Int) -> TextEdit? {
        let ns = text as NSString
        guard textStart >= 0, textStart < ns.length else { return nil }
        let line = ns.lineRange(for: NSRange(location: textStart, length: 0))      // with its line break
        let content = ns.substring(with: line).trimmingCharacters(in: .newlines)
        let hashes = content.prefix { $0 == "#" }.count
        let isEmptyHeading = (1...6).contains(hashes) && content.count > hashes && content.dropFirst(hashes).allSatisfy { $0 == " " || $0 == "\t" }
        guard content.isEmpty || isEmptyHeading else { return nil }
        return TextEdit(range: line, replacement: "", selection: NSRange(location: textStart, length: 0))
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

    /// The third backtick typed on a line with nothing else on it: the block is made then, as Return on its opening fence makes it, closed,
    /// with the caret on an empty line inside, so that no fence is ever shown. Nil if it is not for this: it is typed as it is.
    static func fenceTyped(_ typed: String, at range: NSRange, in text: String) -> TextEdit? {
        guard typed == "`", range.length == 0 else { return nil }
        let ns = text as NSString
        let line = lineBounds(of: range, in: ns)
        guard NSMaxRange(line) == range.location, ns.substring(with: line) == "``" else { return nil }
        let model = LivePreviewModel.parse(text)
        guard model.codeBlock(containing: model.lineIndex(at: range.location)) == nil else { return nil }   // in code, backticks are text
        let opening = "```\n"
        return TextEdit(range: line, replacement: opening + "\n```", selection: NSRange(location: line.location + opening.utf16.count, length: 0))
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

    /// The address a person gave for a link: trimmed, with `https://` put in front of one that names no scheme, and its parentheses
    /// written as `%28` and `%29`, which a link in a note cannot hold. Nil when there is none, or it has a space in it.
    static func linkAddress(_ typed: String) -> String? {
        let address = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty, address.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let withScheme = address.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) == nil ? "https://" + address : address
        return withScheme.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    /// `[text](address)` in place of `range` (the selection, or the caret), with the caret after it. Without text the address is the
    /// text. A link's text is one line with no brackets in it, so line breaks become spaces and brackets become parentheses.
    static func link(text: String, address: String, replacing range: NSRange) -> TextEdit {
        let flat = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        let link = "[\(flat.isEmpty ? address : flat)](\(address))"
        return TextEdit(range: range, replacement: link, selection: NSRange(location: range.location + (link as NSString).length, length: 0))
    }

    // MARK: Editing a link

    /// A link in the text as the sheet that edits it shows it: where it goes and what it is called, as written.
    struct LinkParts: Equatable, Sendable {
        enum Kind: Sendable { case web, note }
        /// The whole link, markers included.
        let range: NSRange
        let kind: Kind
        /// Where it goes: a web address (or a path in the workspace) for `[name](address)`, the note for `[[note#Heading|name]]`.
        let address: String
        /// What it shows. A link to a note that has no name of its own (`[[note]]`) has none here, and shows its note's.
        let name: String
    }

    /// The link `selection` is in: it starts in the part of the link that shows (or at its end), as for `CaretFormat.link`, and ends in the link. Nil where there is none.
    static func linkParts(in text: String, selection: NSRange, inCell: Bool = false) -> LinkParts? {
        let ns = text as NSString
        guard selection.location >= 0, NSMaxRange(selection) <= ns.length else { return nil }
        let model = inCell ? LivePreviewModel.parse(cell: text) : LivePreviewModel.parse(text)
        for inline in model.lines[model.lineIndex(at: selection.location)].inlines
        where selection.location >= inline.content.location && selection.location <= NSMaxRange(inline.content) && NSMaxRange(selection) <= NSMaxRange(inline.range) {
            switch inline.kind {
            case .link(let href):
                return LinkParts(range: inline.range, kind: .web, address: href, name: ns.substring(with: inline.content))
            case .wikiLink:
                let inner = ns.substring(with: NSRange(location: inline.range.location + 2, length: inline.range.length - 4))
                let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                return LinkParts(range: inline.range, kind: .note, address: parts[0], name: parts.count > 1 ? parts[1] : "")
            default: continue
            }
        }
        return nil
    }

    /// The Mac's and the phone's link sheet (Link To, Name; Remove, Cancel, OK), as far as the text goes: for the link the selection is in (Edit Link), which it changes or takes
    /// away, else for a new link in place of the selection (Insert Link).
    struct LinkSheet: Sendable {
        /// The link being changed; nil for a new one.
        let link: LinkParts?
        /// What OK replaces: the link, or the selection.
        let range: NSRange
        /// What the sheet starts with: the link's own, or, for a new link, the selection (as its address too when it is a web address).
        let name: String, address: String

        init(text: String, selection: NSRange, inCell: Bool = false) {
            link = Formatting.linkParts(in: text, selection: selection, inCell: inCell)
            if let link {
                range = link.range; name = link.name; address = link.address
            } else {
                range = selection
                let selected = NSMaxRange(selection) <= (text as NSString).length ? (text as NSString).substring(with: selection) : ""
                name = selected
                address = selected.range(of: #"^https?://\S+$"#, options: .regularExpression) != nil ? selected : ""
            }
        }

        var isEditing: Bool { link != nil }

        /// The address what is typed in Link To makes, as it is written: for a web link, the one it has if that is what was typed (a path in the workspace is not a web address), else a web
        /// address (`linkAddress`); for a link to a note, the note, with nothing in it that would end the link. Nil where it is no use, and OK waits for one.
        func address(typed: String) -> String? {
            let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            switch link?.kind {
            case .web?: return typed == link?.address ? typed : linkAddress(typed)
            case .note?: return typed.isEmpty || typed.contains(where: { "[]|\n".contains($0) }) ? nil : typed
            case nil: return linkAddress(typed)
            }
        }

        /// What OK does: the link, as it is written, made to go where `typed` says and called `name`, with the caret after it. Nil where `typed` is no address.
        func saving(name: String, typed: String) -> TextEdit? {
            guard let address = address(typed: typed) else { return nil }
            guard link?.kind == .note else { return Formatting.link(text: name, address: address, replacing: range) }
            let alias = name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "|", with: "/")
            let text = alias.isEmpty ? "[[\(address)]]" : "[[\(address)|\(alias)]]"
            return TextEdit(range: range, replacement: text, selection: NSRange(location: range.location + (text as NSString).length, length: 0))
        }

        /// What Remove does: the link taken away, its name left as plain text (its address where it has no name). Nil for a new link.
        var removing: TextEdit? {
            guard let link else { return nil }
            let text = link.name.isEmpty ? link.address : link.name
            return TextEdit(range: link.range, replacement: text, selection: NSRange(location: link.range.location + (text as NSString).length, length: 0))
        }
    }

    /// Tab and Shift-Tab on list items: one more (or one less) level of indentation on each list line in the selection.
    /// Nil when the selection has no list line, so the key keeps its ordinary meaning.
    static func indent(_ direction: IndentDirection, in text: String, selection sel: NSRange) -> TextEdit? {
        let block = LineBlock(text, sel)
        var changed = false
        let newLines = block.lines.map { line -> String in
            guard line.isListItem else { return line.raw }
            switch direction {
            case .deeper:
                changed = true
                return "\t" + line.raw
            case .shallower:
                guard let shallower = line.outdentedIndent else { return line.raw }
                changed = true
                return shallower + line.raw.dropFirst(line.indent.count)
            }
        }
        return changed ? block.edit(replacingWith: newLines, caretLine: block.caretLineIndex) : nil
    }

    enum IndentDirection: Sendable { case deeper, shallower }

    // MARK: Return key

    /// What Return should do. An address just written or pasted at the end of the line becomes a link first, and then Return does what
    /// it does after any text: continue the list (same bullet, `[ ]` for tasks, next number) or, on an empty item, end the list. Nil
    /// means "nothing special": let the editor insert a plain newline. `model` is the text as the editor has already parsed it, when it
    /// is current: it is what the line is read from, so that a Return does not parse a long note again.
    static func returnKey(in text: String, caret: Int, model: LivePreviewModel? = nil) -> TextEdit? {
        guard let link = bareLink(endingAt: caret, in: text, model: model) else { return listReturn(in: text, caret: caret, model: model) }
        let linked = link.selection.location      // the caret, after the link, in the text with it
        let next = listReturn(in: link.applied(to: text), caret: linked)
        if let next, next.range != NSRange(location: linked, length: 0) { return listReturn(in: text, caret: caret, model: model) }   // not an insertion: leave the address as it is
        let newline = next ?? TextEdit(range: NSRange(location: linked, length: 0), replacement: "\n", selection: NSRange(location: linked + 1, length: 0))
        return TextEdit(range: link.range, replacement: link.replacement + newline.replacement, selection: newline.selection)
    }

    /// Whether the caret is just after a line's marker (`- `, `- [ ] `, `1. `, `> `, `## `), where the first word of the item or heading goes.
    /// The keyboard, which reads the marker as text and not as the start of something, does not take it for the start of a sentence.
    static func isAfterMarker(in text: String, caret: Int) -> Bool {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return false }
        let lineRange = lineBounds(of: NSRange(location: caret, length: 0), in: ns)
        let line = Line(ns.substring(with: lineRange))
        return line.kind != .plain && caret == lineRange.location + (line.indent + line.markerText).utf16.count
    }

    /// A web address at the end of the line the caret ends, written by itself (after a space or the line's start, not as part of a
    /// link, code or a block that is not text), as the link that shows it: `[address](address)`. A full stop, comma or other mark
    /// after it, or a closing parenthesis it has no opening one for, is not part of it. Nil if there is none.
    static func bareLink(endingAt caret: Int, in text: String, model: LivePreviewModel? = nil) -> TextEdit? {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        let line = lineBounds(of: NSRange(location: caret, length: 0), in: ns)
        guard caret == NSMaxRange(line), let found = bareAddress.firstMatch(in: text, range: line) else { return nil }
        var address = ns.substring(with: found.range(at: 1))
        while let last = address.last {
            let closesNothing = last == ")" && address.filter { $0 == ")" }.count > address.filter { $0 == "(" }.count
            guard ".,;:!?'\"".contains(last) || closesNothing else { break }
            address.removeLast()
        }
        let length = (address as NSString).length
        guard length > "https://".count else { return nil }
        let model = model ?? LivePreviewModel.parse(text)
        switch model.lines[model.lineIndex(at: caret)].kind {
        case .code, .fence, .frontmatter, .table, .rule: return nil
        default: break
        }
        let start = found.range(at: 1).location, tail = ns.substring(with: NSRange(location: start + length, length: caret - start - length))
        let replacement = "[\(address)](\(address))" + tail
        return TextEdit(range: NSRange(location: start, length: caret - start), replacement: replacement,
                        selection: NSRange(location: start + (replacement as NSString).length, length: 0))
    }

    private static let bareAddress = try! NSRegularExpression(pattern: #"(?:^|\s)(https?://[^\s<>]+)$"#, options: .anchorsMatchLines)

    private static func listReturn(in text: String, caret: Int, model: LivePreviewModel? = nil) -> TextEdit? {
        let ns = text as NSString
        guard caret >= 0, caret <= ns.length else { return nil }
        let lineRange = Formatting.lineBounds(of: NSRange(location: caret, length: 0), in: ns)
        let line = Line(ns.substring(with: lineRange))
        let markerEnd = lineRange.location + (line.indent + line.markerText).utf16.count
        let model = model ?? LivePreviewModel.parse(text)
        let lineIndex = model.lineIndex(at: caret)
        if let block = model.codeBlock(containing: lineIndex) { return codeBlockReturn(block, line: lineIndex, in: model, text: ns, caret: caret) }   // code is not a list: no marker to continue
        if case .heading = line.kind, caret == markerEnd, !line.content.isEmpty {
            // Return at the start of a heading pushes it down, `## ` and all, and leaves a blank line above (the caret is after the
            // hidden `## `, and a newline there would leave the marker above and the text below it as plain text)
            return TextEdit(range: NSRange(location: lineRange.location, length: 0), replacement: "\n", selection: NSRange(location: caret + 1, length: 0))
        }
        guard !line.nextMarker.isEmpty, caret >= markerEnd else { return nil }   // plain and heading lines: default newline
        if line.content.trimmingCharacters(in: .whitespaces).isEmpty && caret == lineRange.location + line.raw.utf16.count {
            if line.isListItem, let shallower = line.outdentedIndent {
                // an empty item in a nested list goes back a level, as Shift-Tab, and takes the next marker of the item it is now under
                // (the next number of a numbered parent); Return on it again, at the left margin, ends the list
                let above = lineRange.location == 0 ? [] : ns.substring(to: lineRange.location - 1).components(separatedBy: "\n")
                let nearest = above.reversed().lazy.map(Line.init).first { !$0.isListItem || $0.indent.count <= shallower.count }   // the item's own level ends there
                let parent = nearest.flatMap { $0.isListItem && $0.indent == shallower ? $0 : nil }
                let replacement = shallower + (parent?.nextMarker ?? line.nextMarkerKeepingNumber)
                return TextEdit(range: NSRange(location: lineRange.location, length: line.raw.utf16.count), replacement: replacement,
                                selection: NSRange(location: lineRange.location + replacement.utf16.count, length: 0))
            }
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

    var isListItem: Bool {
        switch kind {
        case .bullet, .task, .numbered: true
        default: false
        }
    }

    /// The indentation one level less (Shift-Tab): without its first tab, or up to four of its spaces. Nil at the left margin.
    var outdentedIndent: String? {
        if indent.hasPrefix("\t") { return String(indent.dropFirst()) }
        let spaces = indent.prefix { $0 == " " }.count
        return spaces > 0 ? String(indent.dropFirst(min(spaces, 4))) : nil
    }

    /// The marker of the same item again, empty: its own number for a numbered item, an unchecked box for a task.
    var nextMarkerKeepingNumber: String {
        if case .numbered = kind { markerText } else { nextMarker }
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
