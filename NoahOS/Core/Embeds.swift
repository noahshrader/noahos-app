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

nonisolated enum EmbedFinder {
    /// `![alt](target)`: group 1 is the alt text, group 2 the target.
    static let markdown = try! NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\(([^)\n]+)\)"#)

    /// The path a markdown image's target names: without `<…>`, a title or percent-encoding. `nil` for a web image, which is
    /// never fetched.
    static func markdownTarget(_ written: String) -> String? {
        var t = written.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("<"), let end = t.firstIndex(of: ">") { t = String(t[t.index(after: t.startIndex)..<end]) }
        else if let q = t.range(of: " \"") { t = String(t[..<q.lowerBound]) }
        if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") || t.hasPrefix("data:") { return nil }
        return t.removingPercentEncoding ?? t
    }

    /// Extensions treated as attachments even when the workspace has none of that kind yet (so a missing image is reported, not dropped).
    static let commonMediaExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "pdf", "mp4", "mov", "mp3", "m4a", "wav"]

    /// Attachment embeds found in the source, in document order, de-duplicated. Web images and note embeds are ignored; a target is an
    /// attachment only if its extension is a common media type or one the workspace already has (`![[Plan v1.2]]` is a note, not a file).
    static func isAttachment(_ target: String, workspaceExtensions: Set<String> = []) -> Bool {
        commonMediaExtensions.union(workspaceExtensions).contains((target as NSString).pathExtension.lowercased())
    }

    /// Pictures a thumbnail can be made of (ImageIO reads these; not SVG or PDF).
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp"]

    static func isImage(_ target: String) -> Bool { imageExtensions.contains((target as NSString).pathExtension.lowercased()) }

    /// The first few picture embeds of a note, in document order: what its thumbnail is chosen from (the first that names
    /// a file the workspace has). `wikiLinks` are the note's links when the caller has found them already.
    static func images(in text: String, wikiLinks: [WikiLink]? = nil, limit: Int = 3) -> [EmbedRef] {
        Array(find(in: text, wikiLinks: wikiLinks).filter { isImage($0.raw) }.prefix(limit))
    }

    /// The `![alt](file)` embeds of a file in the source, each with where it starts. A web image, and a target that is no attachment, is left out.
    static func markdownEmbeds(in text: String, workspaceExtensions: Set<String> = []) -> [(Int, EmbedRef)] {
        let ns = text as NSString
        return markdown.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let t = markdownTarget(ns.substring(with: m.range(at: 2))), isAttachment(t, workspaceExtensions: workspaceExtensions) else { return nil }
            return (m.range.location, EmbedRef(raw: t, kind: .markdown))
        }
    }

    static func find(in text: String, wikiLinks: [WikiLink]? = nil, workspaceExtensions: Set<String> = []) -> [EmbedRef] {
        var hits: [(Int, EmbedRef)] = []
        for link in wikiLinks ?? WikiLinkFinder.find(in: text) where link.isEmbed && isAttachment(link.target, workspaceExtensions: workspaceExtensions) {
            hits.append((link.range.location, EmbedRef(raw: link.target, kind: .wiki)))
        }
        hits += markdownEmbeds(in: text, workspaceExtensions: workspaceExtensions)
        var seen = Set<EmbedRef>()
        return hits.sorted { $0.0 < $1.0 }.map(\.1).filter { seen.insert($0).inserted }
    }
}

nonisolated enum EmbedResolver {
    /// The file an embed in a note of `noteFolder` names, or nil if it is no file (`![[Another Note]]` is a note).
    static func locate(_ ref: EmbedRef, noteFolder: String, index: WorkspaceIndex) -> EmbedResolution? {
        guard EmbedFinder.isAttachment(ref.raw, workspaceExtensions: index.attachmentExtensions) else { return nil }
        return resolve(ref, noteFolder: noteFolder, index: index)
    }

    static func resolve(_ ref: EmbedRef, noteFolder: String, index: WorkspaceIndex) -> EmbedResolution {
        let target = ref.raw
        // explicit path: relative to the note, then to the workspace root
        if target.contains("/") {
            var candidates: [String] = []
            if ref.kind == .markdown { candidates.append(normalizePath(noteFolder.isEmpty ? target : noteFolder + "/" + target)) }
            candidates.append(normalizePath(target))
            for c in candidates { if let hit = index.attachmentPaths[PathKey.normalize(c)] { return .found(hit) } }
        }
        let name = FolderPath.name(of: target)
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

nonisolated extension WorkspaceIndex {
    /// The picture each note's thumbnail shows (relative path), for the notes that have one.
    var thumbnails: [String: String] {
        var result: [String: String] = [:]
        for note in notes { if let picture = thumbnailAttachment(for: note.id) { result[note.id] = picture } }
        return result
    }

    /// The picture a note's thumbnail shows: the first picture it embeds that is a file in the workspace (relative path), or nil.
    func thumbnailAttachment(for id: String) -> String? {
        if let kept = keptThumbnails[id] { return kept }
        let folder = notesByID[id]?.folder ?? ""
        for ref in imageRefs[id] ?? [] {
            if case .found(let path) = EmbedResolver.resolve(ref, noteFolder: folder, index: self) { return path }
        }
        return nil
    }
}
