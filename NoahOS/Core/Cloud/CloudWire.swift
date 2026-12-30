import Foundation
import CryptoKit

// What the Mac and the cloud functions say to each other (`cloud/src/sync.ts`). Keys are camelCase, dates ISO 8601.

nonisolated struct CloudManifestEntry: Codable, Equatable, Sendable {
    var path: String
    /// Nil: the note exists but cannot be read now (an iCloud file not downloaded). The cloud keeps what it has and asks for nothing.
    var sha: String?
    var links: String
}

nonisolated struct CloudNoteUpload: Codable, Equatable, Sendable {
    var path: String
    var sha: String
    var title: String
    var modified: String
    var created: String
    var body: String
    var linkedFrom: [String]
    var linksHash: String
}

nonisolated struct CloudLinksUpload: Codable, Equatable, Sendable {
    var path: String
    var linkedFrom: [String]
    var linksHash: String
}

nonisolated struct CloudManifestAnswer: Codable, Equatable, Sendable {
    var need: [String]
    var needLinks: [String]
    var stale: [String]
    var unchanged: Int
    var outOfScope: Int
}

nonisolated struct CloudNotesAnswer: Codable, Equatable, Sendable {
    struct Rejected: Codable, Equatable, Sendable { var path: String; var reason: String }
    var stored: Int
    var rejected: [Rejected]
}

nonisolated struct CloudRemoveAnswer: Codable, Equatable, Sendable {
    var ok: Bool
    var needsConfirmation: Bool
    var count: Int
    var total: Int
    var removed: Int
}

nonisolated struct CloudSettingsAnswer: Codable, Equatable, Sendable { var ok: Bool; var purged: Int }

nonisolated enum CloudWire {
    /// A short hash of who links to a note, so the cloud sees that only the links changed. Empty for none (what the cloud holds for a new note).
    static func linksHash(_ linkedFrom: [String]) -> String {
        guard !linkedFrom.isEmpty else { return "" }
        return String(DiskState.hash(Data(linkedFrom.joined(separator: "\n").utf8)).prefix(16))
    }

    static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// The settings the cloud is told: the workspace's MCP settings as they are written in its state file, with what the server cannot know.
    static func settingsJSON(_ settings: MCPSettings, timeZone: String = TimeZone.current.identifier, namesComplete: Bool = false) throws -> JSONValue {
        let encoder = JSONEncoder()
        guard case .object(var object) = try JSONDecoder().decode(JSONValue.self, from: encoder.encode(settings)) else { return .null }
        object["timeZone"] = .string(timeZone)
        object["namesComplete"] = .bool(namesComplete)
        object["defaultInstructions"] = .string(MCPInstructions.defaultGeneral)
        return .object(object)
    }
}

/// One entry of the workspace's ledger, as the cloud is told of it.
nonisolated struct CloudLedgerEntry: Codable, Equatable, Sendable {
    var id: String
    var tool: String
    var path: String
    var sha: String
    var source: String
    var at: String
}
