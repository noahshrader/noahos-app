import Foundation

nonisolated struct GranolaHTTPError: LocalizedError {
    let status: Int
    let detail: String
    var errorDescription: String? { "Granola answered HTTP \(status)\(detail.isEmpty ? "" : ": \(detail)")" }
}

nonisolated struct GranolaRPCError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Where the client gets the access token, and a new one when Granola has refused the one it has.
nonisolated struct GranolaTokenSource: Sendable {
    var current: @Sendable () async throws -> String
    var renewed: @Sendable () async throws -> String
}

/// Granola's tools over MCP's streamable HTTP: JSON-RPC posted to one address, answered as JSON or as an event stream. A session
/// is begun on the first call and lasts as long as the client does; each sync makes its own, so there is no session to keep
/// or to recover. Granola throttles per account, so tool calls are spaced.
actor GranolaMCPClient: GranolaTools {
    static let endpoint = URL(string: GranolaOAuth.resource)!
    private static let protocolVersion = "2025-06-18"
    private static let requestTimeout: TimeInterval = 45
    private static let toolSpacing: TimeInterval = 1.2

    private let tokens: GranolaTokenSource
    private let session: URLSession
    private let clientVersion: String
    private var sessionID: String?
    private var negotiatedVersion = GranolaMCPClient.protocolVersion
    private var initialized = false
    private var nextID = 1
    private var lastToolCall: Date?

    init(tokens: GranolaTokenSource, clientVersion: String) {
        self.tokens = tokens
        self.clientVersion = clientVersion
        let configuration = URLSessionConfiguration.ephemeral   // keeps the server's session cookie for as long as this client lives, and no longer
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        session = URLSession(configuration: configuration)
    }

    deinit { session.finishTasksAndInvalidate() }

    // MARK: GranolaTools

    func listMeetings(_ range: GranolaTimeRange) async throws -> String {
        try await callTool("list_meetings", ["time_range": range.rawValue]).text
    }

    func meetings(ids: [String]) async throws -> GranolaToolResult {
        try await callTool("get_meetings", ["meeting_ids": ids])
    }

    func transcriptChunks(meetingID: String, chunkIDs: [Int], version: String) async throws -> GranolaToolResult {
        var arguments: [String: Any] = ["meeting_id": meetingID, "chunk_ids": chunkIDs]
        if !version.isEmpty { arguments["transcript_version"] = version }
        return try await callTool("get_meeting_transcript", arguments)
    }

    func searchTranscripts(meetingID: String, keywords: [String]) async throws -> GranolaToolResult {
        try await callTool("search_transcripts", ["keywords": keywords, "meeting_ids": [meetingID], "limit": 20])
    }

    func attachments(meetingID: String, ids: [String]) async throws -> GranolaToolResult {
        try await callTool("get_meeting_attachment", ["meeting_id": meetingID, "attachment_ids": ids])
    }

    // MARK: Tools

    private func callTool(_ name: String, _ arguments: [String: Any]) async throws -> GranolaToolResult {
        try await begin()
        if let last = lastToolCall {
            let wait = Self.toolSpacing - Date().timeIntervalSince(last)
            if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        }
        lastToolCall = Date()
        return GranolaRPC.toolResult(from: try await request("tools/call", ["name": name, "arguments": arguments]))
    }

    // MARK: Session

    private func begin() async throws {
        guard !initialized else { return }
        let result = try await request("initialize", [
            "protocolVersion": Self.protocolVersion, "capabilities": [String: Any](),
            "clientInfo": ["name": "noahos-granola-sync", "version": clientVersion],
        ])
        if let version = result["protocolVersion"] as? String { negotiatedVersion = version }
        initialized = true
        _ = try? await post(["jsonrpc": "2.0", "method": "notifications/initialized"], expectsAnswer: false)
    }

    /// One JSON-RPC call and its `result`.
    private func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let id = nextID
        nextID += 1
        guard let message = try await post(["jsonrpc": "2.0", "id": id, "method": method, "params": params], expectsAnswer: true, id: id) else {
            throw GranolaRPCError(message: "Granola sent no answer to \(method).")
        }
        if let error = message["error"] as? [String: Any] { throw GranolaRPCError(message: error["message"] as? String ?? "Granola reported an error for \(method).") }
        return message["result"] as? [String: Any] ?? [:]
    }

    /// Posts one message. A token Granola refuses is renewed once and the message sent again; a session it no longer knows is
    /// begun again once.
    private func post(_ body: [String: Any], expectsAnswer: Bool, id: Int? = nil) async throws -> [String: Any]? {
        var token = try await tokens.current()
        var renewed = false, restarted = false
        while true {
            let (data, response) = try await send(body, token: token)
            switch response.statusCode {
            case 200..<300:
                return expectsAnswer ? GranolaRPC.answer(in: data, contentType: response.value(forHTTPHeaderField: "Content-Type") ?? "", id: id) : nil
            case 401 where !renewed:
                renewed = true
                token = try await tokens.renewed()
            case 401, 403:
                throw GranolaReconnectNeeded(reason: "Granola no longer accepts this sign-in. Reconnect your account in Settings.")
            case 404 where sessionID != nil && !restarted && (body["method"] as? String) != "initialize":
                restarted = true                                   // the server forgot the session: begin another, then send this again
                sessionID = nil; initialized = false
                try await begin()
            default:
                throw GranolaHTTPError(status: response.statusCode, detail: Self.excerpt(data))
            }
        }
    }

    private func send(_ body: [String: Any], token: String) async throws -> (Data, HTTPURLResponse) {
        // Granola is asked for a plain JSON answer first, which is what it gives when it can; one that insists on an event
        // stream is asked again with both.
        for accept in ["application/json", "application/json, text/event-stream"] {
            var request = URLRequest(url: Self.endpoint, timeoutInterval: Self.requestTimeout)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(accept, forHTTPHeaderField: "Accept")
            if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
            if initialized { request.setValue(negotiatedVersion, forHTTPHeaderField: "MCP-Protocol-Version") }
            let (data, raw) = try await session.data(for: request)
            guard let response = raw as? HTTPURLResponse else { throw GranolaHTTPError(status: 0, detail: "no HTTP response") }
            if response.statusCode == 406, accept == "application/json" { continue }
            if let id = response.value(forHTTPHeaderField: "Mcp-Session-Id"), !id.isEmpty { sessionID = id }
            return (data, response)
        }
        throw GranolaHTTPError(status: 406, detail: "")
    }

    private static func excerpt(_ data: Data) -> String {
        GranolaText.collapseWhitespace(String(decoding: data.prefix(300), as: UTF8.self))
    }
}
