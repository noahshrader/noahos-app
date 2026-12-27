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

    /// One line of a checklist: its text with the Markdown that styles it taken off, and whether its box is checked.
    struct CheckItem: Equatable, Sendable {
        let title: String
        let isDone: Bool
    }

    /// The checklist under the heading named `heading` (any level, in any case): the task lines up to the next heading of that level or a higher one, in order, with
    /// their boxes. Other lines are left out. Empty where there is no such section or it holds no tasks.
    static func checklist(under heading: String, in text: String) -> [CheckItem] {
        var level: Int?
        var items: [CheckItem] = []
        text.enumerateLines { raw, stop in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let found = headingLevel(of: line) {
                if let level {
                    if found <= level { stop = true }      // the section is over
                } else if markerless(line).localizedCaseInsensitiveCompare(heading) == .orderedSame {
                    level = found
                }
                return
            }
            guard level != nil, let match = task.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return }
            let ns = line as NSString
            let title = emphasis.stringByReplacingMatches(in: ns.substring(from: match.range(at: 2).location), range: NSRange(location: 0, length: ns.length - match.range(at: 2).location), withTemplate: "")
            items.append(CheckItem(title: title.trimmingCharacters(in: .whitespaces), isDone: ns.substring(with: match.range(at: 1)).lowercased() == "x"))
        }
        return items
    }

    private static let task = try! NSRegularExpression(pattern: #"^[-*+]\s+\[([ xX])\]\s+(.*)$"#)
    /// The marks of bold, italic and strike-through and of inline code: what a checklist's words are shown without.
    private static let emphasis = try! NSRegularExpression(pattern: #"\*\*|__|~~|`"#)

    private static func headingLevel(of line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        return (1...6).contains(hashes) && line.dropFirst(hashes).first == " " ? hashes : nil
    }

    private static let marker = try! NSRegularExpression(pattern: #"^(?:#{1,6}\s+|>\s*|[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)+"#)

    private static func markerless(_ line: String) -> String {
        let range = NSRange(location: 0, length: (line as NSString).length)
        let end = marker.firstMatch(in: line, range: range).map { NSMaxRange($0.range) } ?? 0
        return (line as NSString).substring(from: end).trimmingCharacters(in: .whitespaces)
    }
}
