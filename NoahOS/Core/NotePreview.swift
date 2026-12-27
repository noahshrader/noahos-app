import Foundation

/// A glimpse of what a note says, as plain lines: for a card that shows a note without opening it.
nonisolated enum NotePreview {
    /// The first `maxLines` lines of the note's text with something in them, after its frontmatter and a first heading that is only the note's own `title`, each with the
    /// Markdown that marks what kind of line it is (a heading's hashes, a quote's bar, a list's bullet or number, a task's checkbox) taken off.
    static func lines(of text: String, title: String, maxLines: Int = 8) -> [String] {
        let ns = text as NSString
        let front = MarkdownBlocks.scan(text).frontmatter.map(NSMaxRange) ?? 0
        var lines: [String] = []
        var isFirst = true
        ns.substring(from: front).enumerateLines { raw, stop in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("```") || line.hasPrefix("~~~") { return }
            let plain = Self.markerless(line)
            defer { isFirst = false }
            if isFirst, line.hasPrefix("#"), plain.localizedCaseInsensitiveCompare(title) == .orderedSame { return }      // the title is shown apart
            if !plain.isEmpty { lines.append(plain) }
            if lines.count >= maxLines { stop = true }
        }
        return lines
    }

    private static let marker = try! NSRegularExpression(pattern: #"^(?:#{1,6}\s+|>\s*|[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)+"#)

    private static func markerless(_ line: String) -> String {
        let range = NSRange(location: 0, length: (line as NSString).length)
        let end = marker.firstMatch(in: line, range: range).map { NSMaxRange($0.range) } ?? 0
        return (line as NSString).substring(from: end).trimmingCharacters(in: .whitespaces)
    }
}
