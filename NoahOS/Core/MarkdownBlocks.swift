import Foundation

/// Where YAML frontmatter and fenced code blocks sit in a note. One scanner shared by the styler and the tag parser,
/// so both agree on what is "prose". Ranges are UTF-16 (NSRange) and never modify the text.
nonisolated struct MarkdownBlocks: Sendable {
    var frontmatter: NSRange?       // opening fence through the end of the closing fence line
    var codeFences: [NSRange]       // opening fence line through the end of the closing fence line (or end of text)

    var excluded: [NSRange] { (frontmatter.map { [$0] } ?? []) + codeFences }

    func isProse(_ location: Int) -> Bool { !excluded.contains { NSLocationInRange(location, $0) } }

    static func scan(_ text: String) -> MarkdownBlocks {
        let ns = text as NSString
        var blocks = MarkdownBlocks(frontmatter: nil, codeFences: [])
        var inFront = ns.hasPrefix("---\n") || ns.hasPrefix("---\r\n")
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
        return blocks
    }
}
