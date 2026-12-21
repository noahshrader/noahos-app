import Foundation

/// One `[[Target#Heading|Alias]]` (or `![[...]]`) in a note's source. Read-only: nothing here edits text.
nonisolated struct WikiLink: Hashable, Sendable {
    let range: NSRange        // the whole `[[...]]` (and the leading `!` of an embed)
    let targetRange: NSRange  // just the target part, the only part a rename rewrites
    let target: String        // as written, without heading or alias
    let heading: String?
    let alias: String?
    let isEmbed: Bool
}

nonisolated enum WikiLinkFinder {
    private static let pattern = try! NSRegularExpression(pattern: #"(!?)\[\[([^\]\n]+)\]\]"#)

    /// Every wiki link outside code, in document order. Links in frontmatter properties count (`related: "[[Note]]"`),
    /// so they show as backlinks and follow a rename.
    static func find(in text: String, blocks: MarkdownBlocks? = nil) -> [WikiLink] {
        let ns = text as NSString
        let blocks = blocks ?? MarkdownBlocks.scan(text)
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard !blocks.isCode(m.range.location) else { return nil }
            let inner = m.range(at: 2)
            var targetEnd = NSMaxRange(inner)
            var alias: String?
            if let bar = firstIndex(of: "|", in: ns, range: inner) {
                alias = ns.substring(with: NSRange(location: bar + 1, length: NSMaxRange(inner) - bar - 1))
                targetEnd = bar
                // inside a table cell the bar is written `\|`; the backslash belongs to the table, not to the target
                if targetEnd > inner.location, ns.character(at: targetEnd - 1) == 0x5C { targetEnd -= 1 }
            }
            var heading: String?
            if let hash = firstIndex(of: "#", in: ns, range: NSRange(location: inner.location, length: targetEnd - inner.location)) {
                heading = ns.substring(with: NSRange(location: hash + 1, length: targetEnd - hash - 1)).trimmingCharacters(in: .whitespaces)
                targetEnd = hash
            }
            let targetRange = NSRange(location: inner.location, length: targetEnd - inner.location)
            return WikiLink(range: m.range, targetRange: targetRange,
                            target: ns.substring(with: targetRange).trimmingCharacters(in: .whitespaces),
                            heading: heading?.isEmpty == false ? heading : nil, alias: alias, isEmbed: m.range(at: 1).length == 1)
        }
    }

    /// The link the caret is in or touching, if any.
    static func link(at caret: Int, in text: String) -> WikiLink? {
        find(in: text).first { caret >= $0.range.location && caret <= NSMaxRange($0.range) }
    }

    /// The first heading line whose text matches `heading` (case- and diacritic-insensitive), for jumping to `[[Note#Heading]]`.
    static func headingRange(_ heading: String, in text: String) -> NSRange? {
        let ns = text as NSString
        let blocks = MarkdownBlocks.scan(text)
        let wanted = NoteSearch.fold(PathKey.normalize(heading))
        var found: NSRange?
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, line, _, stop in
            guard blocks.isProse(line.location) else { return }
            let s = ns.substring(with: line)
            let hashes = s.prefix { $0 == "#" }.count
            guard (1...6).contains(hashes), s.dropFirst(hashes).first == " " else { return }
            let title = s.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
            if NoteSearch.fold(PathKey.normalize(title)) == wanted { found = line; stop.pointee = true }
        }
        return found
    }

    private static func firstIndex(of ch: Character, in ns: NSString, range: NSRange) -> Int? {
        let r = ns.range(of: String(ch), options: .literal, range: range)
        return r.location == NSNotFound ? nil : r.location
    }
}

/// How a link is handed to the text view: as a `.link` attribute, which the system draws and clicks like any link.
nonisolated enum WikiLinkURL {
    static func make(target: String, heading: String?) -> URL? {
        var c = URLComponents()
        c.scheme = "noahos-link"; c.host = "open"
        c.queryItems = [URLQueryItem(name: "t", value: target)] + (heading.map { [URLQueryItem(name: "h", value: $0)] } ?? [])
        return c.url
    }

    static func parse(_ url: URL) -> (target: String, heading: String?)? {
        guard url.scheme == "noahos-link", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        return (items.first { $0.name == "t" }?.value ?? "", items.first { $0.name == "h" }?.value)
    }
}

/// Where a link points. Never guesses between two equally good notes.
nonisolated enum LinkResolution: Hashable, Sendable {
    case found(String)         // note id
    case ambiguous([String])
    case missing
}

nonisolated extension VaultIndex {
    /// What a link target is looked up by: normalized, without `.md` or a leading slash.
    static func linkKey(_ target: String) -> String {
        var key = PathKey.normalize(target)
        if key.hasSuffix(".md") { key.removeLast(3) }
        while key.hasPrefix("/") { key.removeFirst() }
        return key
    }

    /// The note name a link key ends in: what the notes of that name are found by when the key is not a whole path.
    static func linkName(ofKey key: String) -> String { key.split(separator: "/").last.map(String.init) ?? key }

    /// Finds the note a link target names, the way Obsidian-style vaults write them: a full path (`Folder/Note`), a path
    /// ending (`Sub/Note`) or just a name (`Note`), with or without `.md`. Several notes sharing a name resolve to the one
    /// beside the linking note, else the one nearest the vault root; a tie is `ambiguous`.
    func resolveNote(_ target: String, from sourceFolder: String) -> LinkResolution {
        let key = Self.linkKey(target)
        guard !key.isEmpty else { return .missing }
        if let id = noteIDsByPathKey[key] { return .found(id) }
        let name = Self.linkName(ofKey: key)
        var candidates = noteIDsByName[name] ?? []
        if key.contains("/") { candidates = candidates.filter { PathKey.normalize($0).dropLast(3).hasSuffix("/" + key) } }
        if candidates.count <= 1 { return candidates.first.map(LinkResolution.found) ?? .missing }
        let beside = candidates.filter { notesByID[$0]?.folder == sourceFolder }
        if beside.count == 1 { return .found(beside[0]) }
        let depth = { (id: String) in id.split(separator: "/").count }
        let shallowest = candidates.map(depth).min()!
        let nearest = candidates.filter { depth($0) == shallowest }
        return nearest.count == 1 ? .found(nearest[0]) : .ambiguous(candidates.sorted())
    }
}
