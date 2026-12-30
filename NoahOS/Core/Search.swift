import Foundation

nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    let id: String          // note id
    let inTitle: Bool       // every word is in the title: shown before notes that only match in the text
    let snippet: String?    // a line of text around the first match, when the match is in the body
}

/// Title and full-text search over the in-memory index. Every word must match (in the title or the text); case,
/// accents and width are ignored. The texts are folded once when indexed, so a query is a plain byte search over
/// about 13 MB, and there is no separate search index to keep in step with the files.
nonisolated enum NoteSearch {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    private static let snippetLimit = 200      // snippets are built for the first hits only: they are what is on screen

    /// The form text is matched in: lowercase, no accents, no width variants.
    static func fold(_ s: String) -> String { s.folding(options: options, locale: nil) }

    static func words(in query: String) -> [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Notes whose title and text contain every word: title matches first, newest first within each group.
    /// Returns what it has so far when `isCancelled` turns true.
    static func search(_ query: String, in index: WorkspaceIndex, isCancelled: () -> Bool = { false }) -> [SearchHit] {
        let words = words(in: query)
        guard !words.isEmpty else { return [] }
        let needles = words.map { Array(fold($0).utf8) }
        var found: [(id: String, inTitle: Bool, modified: Date)] = []
        for note in index.notes {
            if isCancelled() { break }
            let title = index.foldedTitles[note.id] ?? []
            var inTitle = true, matched = true
            for needle in needles where !contains(title, needle) {
                inTitle = false
                if !(index.foldedTexts[note.id].map { contains($0, needle) } ?? false) { matched = false; break }
            }
            if matched { found.append((note.id, inTitle, note.modified)) }
        }
        found.sort { ($0.inTitle ? 0 : 1, $1.modified) < ($1.inTitle ? 0 : 1, $0.modified) }
        return found.enumerated().map { n, f in
            let snippet = !f.inTitle && n < snippetLimit ? index.texts[f.id].flatMap { snippet(in: $0, words: words) } : nil
            return SearchHit(id: f.id, inTitle: f.inTitle, snippet: snippet)
        }
    }

    /// The notes a query finds, best match first, and the text around each match by note id. The search runs off the calling task, which
    /// cancelling stops (what has been found is then partial: check `Task.isCancelled` before using it).
    static func find(_ query: String, in index: WorkspaceIndex) async -> (notes: [NoteRecord], snippets: [String: String]) {
        let scan = Task.detached(priority: .userInitiated) { search(query, in: index, isCancelled: { Task.isCancelled }) }
        let hits = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        return (hits.compactMap { index.notesByID[$0.id] },
                Dictionary(hits.compactMap { hit in hit.snippet.map { (hit.id, $0) } }, uniquingKeysWith: { first, _ in first }))
    }

    /// The line holding the first match of any word, trimmed to a readable window around it.
    static func snippet(in text: String, words: [String]) -> String? {
        guard let at = words.compactMap({ text.range(of: $0, options: options)?.lowerBound }).min() else { return nil }
        return snippet(in: text, at: at)
    }

    static func snippet(in text: String, at i: String.Index, radius: Int = 70) -> String {
        let lineStart = text[..<i].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        let lineEnd = text[i...].firstIndex(of: "\n") ?? text.endIndex
        let from = text.index(i, offsetBy: -radius, limitedBy: lineStart) ?? lineStart
        let to = text.index(i, offsetBy: radius, limitedBy: lineEnd) ?? lineEnd
        let body = text[from..<to].trimmingCharacters(in: .whitespaces)
        return (from > lineStart ? "…" : "") + body + (to < lineEnd ? "…" : "")
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        return haystack.withUnsafeBufferPointer { h in
            needle.withUnsafeBufferPointer { n in
                h.baseAddress != nil && memmem(h.baseAddress!, h.count, n.baseAddress!, n.count) != nil
            }
        }
    }
}
