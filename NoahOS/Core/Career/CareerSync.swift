import Foundation

/// What the cloud says of Career Discovery (`cloud/src/career/index.ts`): whether it holds the feature as on, when it last took in the settings and last ran, and how each source's last
/// check went.
nonisolated struct CareerStatus: Codable, Equatable, Sendable {
    var ok: Bool
    var enabled: Bool
    var updatedAt: String?
    var lastRunAt: String?
    /// How many sources the profile reads.
    var watching: Int
    /// Roles found that are still listed and not dismissed; nil from a cloud that does not say.
    var roles: Int?
    var sources: [CareerSourceStatus]
}

nonisolated struct CareerSourceStatus: Codable, Equatable, Sendable, Identifiable {
    var kind: String
    var address: String
    var name: String
    var checkedAt: String?
    /// Nil until the source has been checked.
    var ok: Bool?
    var error: String?
    var listings: Int
    var id: String { address }
}

/// What a run found (`cloud/src/career/run.ts`), as much as the app shows: whether it ran, and how many openings are new.
nonisolated struct CareerRun: Codable, Equatable, Sendable {
    /// "off" when the cloud holds the feature as off; nil when it ran.
    var skipped: String?
    var found: Int
    var added: Int
}

/// The Mac's side of Career Discovery's switch: tells the cloud the settings, and asks what it holds of them. It sends nothing until it is asked to, and what it sends while the feature
/// is off is only that: no profile.
nonisolated struct CareerSync: Sendable {
    let transport: any CloudTransport

    /// Tells the cloud the settings. While the feature is off, only that it is.
    @discardableResult func push(_ settings: CareerSettings) async throws -> CareerStatus {
        try await call("career-settings", .object(["settings": try Self.wire(settings)]))
    }

    func status() async throws -> CareerStatus { try await call("career-status", .object([:])) }

    /// Asks the cloud to look now instead of at its daily time; it answers with what it found, and `status()` then says the rest.
    func runNow() async throws -> CareerRun { try await call("career-run", .object([:])) }

    /// What the cloud is sent of the settings: all of them while the feature is on, and `enabled: false` alone while it is off.
    static func wire(_ settings: CareerSettings) throws -> JSONValue {
        guard settings.enabled else { return .object(["enabled": .bool(false)]) }
        return try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(settings))
    }

    private func call<Response: Decodable>(_ operation: String, _ body: JSONValue) async throws -> Response {
        let (status, data) = try await transport.post(operation, body: JSONEncoder().encode(body))
        guard status == 200 else { throw CloudError(message: CloudSyncEngine.reason(status: status, data: data)) }
        do { return try JSONDecoder().decode(Response.self, from: data) }
        catch { throw CloudError(message: "The cloud’s answer was not understood.") }
    }
}
