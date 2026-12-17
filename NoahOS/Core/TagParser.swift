import Foundation

nonisolated enum TagParser {
    private static let inline = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_#/&\\])#([\p{L}\p{N}_\-/]*\p{L}[\p{L}\p{N}_\-/]*)"#)
    private static let codeSpan = try! NSRegularExpression(pattern: #"`[^`\n]*`"#)
    /// `[[Note#Heading]]` and `[text](#anchor)`: a `#` inside a link target is not a tag
    private static let linkTarget = try! NSRegularExpression(pattern: #"\[\[[^\]\n]*\]\]|\]\([^)\n]*\)"#)

    /// Frontmatter `tags:` / `tag:` values plus inline #tags outside code and links, lowercased (tags are case-insensitive).
    /// Read-only: nothing here edits text.
    static func tags(in text: String) -> [String] {
        let blocks = MarkdownBlocks.scan(text)
        let ns = text as NSString
        var found = Set<String>()
        if let f = blocks.frontmatter { found.formUnion(frontmatterTags(ns.substring(with: f))) }
        // inline tags: blank out frontmatter and fenced code (same length, so offsets stay valid), then drop inline code spans
        let prose = NSMutableString(string: text)
        for r in blocks.excluded { prose.replaceCharacters(in: r, with: String(repeating: " ", count: r.length)) }
        var cleaned = prose as String
        for regex in [codeSpan, linkTarget] {
            cleaned = regex.stringByReplacingMatches(in: cleaned, range: NSRange(location: 0, length: (cleaned as NSString).length), withTemplate: " ")
        }
        let cleanedNS = cleaned as NSString
        for m in inline.matches(in: cleaned, range: NSRange(location: 0, length: cleanedNS.length)) {
            found.insert(cleanedNS.substring(with: m.range(at: 1)))
        }
        return Set(found.map { $0.lowercased() }).sorted()
    }

    static func frontmatterTags(_ front: String) -> [String] {
        var out: [String] = []
        let lines = front.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let lower = line.lowercased()
            if lower.hasPrefix("tags:") || lower.hasPrefix("tag:") {
                let value = line[line.index(after: line.firstIndex(of: ":")!)...].trimmingCharacters(in: .whitespaces)
                if value.isEmpty {
                    var j = i + 1
                    while j < lines.count {
                        let item = lines[j].trimmingCharacters(in: .whitespaces)
                        guard item.hasPrefix("- ") else { break }   // a real list marker; not the closing `---` fence
                        out.append(clean(String(item.dropFirst())))
                        j += 1
                    }
                    i = j; continue
                }
                var v = value
                if v.hasPrefix("[") && v.hasSuffix("]") { v = String(v.dropFirst().dropLast()) }
                out += v.split(whereSeparator: { $0 == "," }).map { clean(String($0)) }
                    .flatMap { $0.split(separator: " ").map(String.init) }
            }
            i += 1
        }
        return out.filter { !$0.isEmpty }
    }

    private static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if t.hasPrefix("#") { t.removeFirst() }
        return t
    }
}
