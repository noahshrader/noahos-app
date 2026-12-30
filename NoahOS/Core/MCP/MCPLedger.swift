import Foundation

/// What providers have already contributed, by the key they gave it (`contribution_id`), so a scheduled workflow that runs again, or a
/// retry, adds nothing twice. It is a file in the workspace (`.noahos/mcp-ledger.json`), so that it goes with the workspace and the Mac that
/// serves it can change. An entry stays when the person deletes the note: that is how a note they threw away is not made again.
nonisolated struct MCPLedger: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// The note it made, or added to, when last known.
        var path: String
        /// The hash of what the provider wrote (the note's text under its properties, or the section appended), which `create_note` with
        /// `on_duplicate: update` compares with the note as it is now, to know the person has not edited it.
        var sha: String
        var at: Date
        var source: String
        var tool: String
    }

    var version = 1
    var entries: [String: Entry] = [:]

    private static let limit = 5000

    mutating func record(_ key: String, _ entry: Entry) {
        entries[key] = entry
        if entries.count > Self.limit {   // the oldest go first
            for (k, _) in entries.sorted(by: { $0.value.at < $1.value.at }).prefix(entries.count - Self.limit) { entries[k] = nil }
        }
    }
}

nonisolated enum MCPLedgerFile {
    static func url(in root: URL) -> URL { root.appendingPathComponent(".noahos/mcp-ledger.json") }

    private static func decode(_ url: URL) throws -> MCPLedger {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MCPLedger.self, from: Data(contentsOf: url))
    }

    private static func encode(_ ledger: MCPLedger) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(ledger)
    }

    /// The ledger as it is on disk now; empty if there is none. A file that cannot be read is an error (it is never replaced).
    static func load(in root: URL) throws -> MCPLedger {
        let url = url(in: root)
        var coordError: NSError?
        var result: Result<MCPLedger, Error> = .success(MCPLedger())
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            guard FileManager.default.fileExists(atPath: u.path) else { return }
            result = Result { try decode(u) }
        }
        if let coordError { throw coordError }
        return try result.get()
    }

    /// Reads the ledger, lets `change` alter it and writes it back, as one coordinated change (a ledger another device wrote meanwhile is
    /// not lost).
    @discardableResult
    static func update(in root: URL, _ change: (inout MCPLedger) -> Void) throws -> MCPLedger {
        let url = url(in: root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordError: NSError?
        var result: Result<MCPLedger, Error>!
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMerging, error: &coordError) { u in
            result = Result {
                var ledger = FileManager.default.fileExists(atPath: u.path) ? try decode(u) : MCPLedger()
                change(&ledger)
                try encode(ledger).write(to: u, options: .atomic)
                return ledger
            }
        }
        if let coordError { throw coordError }
        return try result.get()
    }
}
