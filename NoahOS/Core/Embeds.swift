import Foundation

nonisolated struct EmbedRef: Hashable, Sendable {
    enum Kind: Sendable { case wiki, markdown }
    let raw: String      // target as written, before resolution
    let kind: Kind
}

nonisolated enum EmbedResolution: Hashable, Sendable {
    case found(String)            // relative path of the attachment
    case ambiguous([String])      // several files share the name: never guess
    case missing
}

nonisolated struct ResolvedEmbed: Identifiable, Hashable, Sendable {
    var id: String { "\(ref.kind)|\(ref.raw)" }
    let ref: EmbedRef
    let resolution: EmbedResolution
}

nonisolated enum EmbedFinder {
    private static let wiki = try! NSRegularExpression(pattern: #"!\[\[([^\]\n]+)\]\]"#)
    private static let markdown = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]\(([^)\n]+)\)"#)

    /// Extensions treated as attachments even when the vault has none of that kind yet (so a missing image is reported, not dropped).
    static let commonMediaExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "pdf", "mp4", "mov", "mp3", "m4a", "wav"]

    /// Attachment embeds found in the source, in document order, de-duplicated. Web images and note embeds are ignored; a target is an
    /// attachment only if its extension is a common media type or one the vault already has (`![[Plan v1.2]]` is a note, not a file).
    static func find(in text: String, vaultExtensions: Set<String> = []) -> [EmbedRef] {
        let known = commonMediaExtensions.union(vaultExtensions)
        func isAttachment(_ target: String) -> Bool { known.contains((target as NSString).pathExtension.lowercased()) }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var hits: [(Int, EmbedRef)] = []
        for m in wiki.matches(in: text, range: full) {
            var t = ns.substring(with: m.range(at: 1))
            if let cut = t.firstIndex(where: { $0 == "|" || $0 == "#" }) { t = String(t[..<cut]) }
            t = t.trimmingCharacters(in: .whitespaces)
            guard isAttachment(t) else { continue }
            hits.append((m.range.location, EmbedRef(raw: t, kind: .wiki)))
        }
        for m in markdown.matches(in: text, range: full) {
            var t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("<"), let end = t.firstIndex(of: ">") { t = String(t[t.index(after: t.startIndex)..<end]) }
            else if let q = t.range(of: " \"") { t = String(t[..<q.lowerBound]) }
            if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") || t.hasPrefix("data:") { continue }
            t = t.removingPercentEncoding ?? t
            guard isAttachment(t) else { continue }
            hits.append((m.range.location, EmbedRef(raw: t, kind: .markdown)))
        }
        var seen = Set<EmbedRef>()
        return hits.sorted { $0.0 < $1.0 }.map(\.1).filter { seen.insert($0).inserted }
    }
}

nonisolated enum EmbedResolver {
    static func resolve(_ ref: EmbedRef, noteFolder: String, index: VaultIndex) -> EmbedResolution {
        let target = ref.raw
        // explicit path: relative to the note, then to the vault root
        if target.contains("/") {
            var candidates: [String] = []
            if ref.kind == .markdown { candidates.append(normalizePath(noteFolder.isEmpty ? target : noteFolder + "/" + target)) }
            candidates.append(normalizePath(target))
            for c in candidates { if let hit = index.attachmentPaths[PathKey.normalize(c)] { return .found(hit) } }
        }
        let name = (target as NSString).lastPathComponent
        let matches = index.attachmentsByName[PathKey.normalize(name)] ?? []
        if matches.count == 1 { return .found(matches[0]) }
        if matches.count > 1 { return .ambiguous(matches.sorted()) }  // never guess between same-named files
        return .missing
    }

    private static func normalizePath(_ p: String) -> String {
        var out: [Substring] = []
        for part in p.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { if !out.isEmpty { out.removeLast() }; continue }
            out.append(part)
        }
        return out.joined(separator: "/")
    }
}
