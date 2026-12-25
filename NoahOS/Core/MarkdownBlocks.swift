import Foundation

/// Where YAML frontmatter, fenced code blocks and inline code spans sit in a note. One scanner shared by the styler, the
/// tag parser and the link finder, so all of them agree on what is "prose". Ranges are UTF-16 (NSRange) and never modify the text.
nonisolated struct MarkdownBlocks: Sendable {
    var frontmatter: NSRange?       // opening fence through the end of the closing fence line
    var codeFences: [NSRange]       // opening fence line through the end of the closing fence line (or end of text)
    var codeSpans: [NSRange] = []   // `inline code` outside the above

    var excluded: [NSRange] { (frontmatter.map { [$0] } ?? []) + codeFences + codeSpans }

    private static let codeSpan = try! NSRegularExpression(pattern: #"`[^`\n]+`"#)

    /// Inside a fenced block or an inline code span.
    func isCode(_ location: Int) -> Bool { Self.contains(location, in: codeFences) || Self.contains(location, in: codeSpans) }

    /// Binary search: both lists are in document order and do not overlap.
    private static func contains(_ location: Int, in ranges: [NSRange]) -> Bool {
        var lo = 0, hi = ranges.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if location < ranges[mid].location { hi = mid - 1 }
            else if location >= NSMaxRange(ranges[mid]) { lo = mid + 1 }
            else { return true }
        }
        return false
    }

    func isProse(_ location: Int) -> Bool {
        !isCode(location) && !(frontmatter.map { NSLocationInRange(location, $0) } ?? false)
    }

    /// Whether the text begins as frontmatter does: with a line of three dashes.
    static func startsFrontmatter(_ text: NSString) -> Bool { text.hasPrefix("---\n") || text.hasPrefix("---\r\n") }

    static func scan(_ text: String) -> MarkdownBlocks {
        let ns = text as NSString
        var blocks = MarkdownBlocks(frontmatter: nil, codeFences: [])
        var inFront = startsFrontmatter(ns)
        var frontStart = 0
        var fence: (marker: Character, count: Int, start: Int)?
        var isFirstLine = true

        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, lineRange, enclosing, _ in
            let line = ns.substring(with: lineRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inFront {
                if isFirstLine { frontStart = enclosing.location }
                else if trimmed == "---" || trimmed == "..." {
                    blocks.frontmatter = NSRange(location: frontStart, length: NSMaxRange(lineRange) - frontStart)
                    inFront = false
                }
                isFirstLine = false
                return
            }
            isFirstLine = false
            if let open = fence {
                let run = trimmed.prefix { $0 == open.marker }
                if run.count >= open.count && trimmed.dropFirst(run.count).allSatisfy({ $0 == " " }) {
                    blocks.codeFences.append(NSRange(location: open.start, length: NSMaxRange(lineRange) - open.start))
                    fence = nil
                }
            } else if let marker = trimmed.first, marker == "`" || marker == "~" {
                let run = trimmed.prefix { $0 == marker }
                if run.count >= 3 { fence = (marker, run.count, lineRange.location) }
            }
        }
        if inFront { blocks.frontmatter = nil }   // never closed: not frontmatter
        if let open = fence { blocks.codeFences.append(NSRange(location: open.start, length: ns.length - open.start)) }
        let blocked = blocks.excluded
        blocks.codeSpans = codeSpan.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
            .filter { span in !blocked.contains { NSLocationInRange(span.location, $0) } }
        return blocks
    }
}
