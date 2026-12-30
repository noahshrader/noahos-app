import Foundation

/// One HTTP/1.1 request, as far as MCP's transport needs: no sockets in it, so the parsing and the routing are tested with bytes.
nonisolated struct HTTPRequest: Equatable, Sendable {
    let method: String
    let path: String
    /// Names in lowercase.
    let headers: [String: String]
    let body: Data
}

nonisolated struct HTTPResponse: Equatable, Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    static func text(_ status: Int, _ text: String, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, headers: headers.merging(["Content-Type": "text/plain; charset=utf-8"]) { a, _ in a }, body: Data(text.utf8))
    }

    static func json(_ status: Int, _ value: JSONValue, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a }, body: value.data())
    }

    private static let reasons = [100: "Continue", 200: "OK", 202: "Accepted", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
                                  405: "Method Not Allowed", 413: "Content Too Large", 415: "Unsupported Media Type", 431: "Request Header Fields Too Large", 500: "Internal Server Error"]

    /// The bytes to send. The connection is closed after each answer, so a request never waits behind another.
    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reasons[status] ?? "Status")\r\n"
        var all = headers
        all["Content-Length"] = String(body.count)
        all["Connection"] = "close"
        all["Cache-Control"] = "no-store"
        for (name, value) in all.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        return Data((head + "\r\n").utf8) + body
    }
}

nonisolated enum HTTPParse: Equatable, Sendable {
    /// Not all of the request has arrived. `sendContinue` is set once when the headers ask for a `100 Continue` before the body.
    case needMore(sendContinue: Bool)
    case request(HTTPRequest, consumed: Int)
    case invalid(status: Int, reason: String)

    static let maxHeaderBytes = 16 * 1024
    static let maxBodyBytes = 1024 * 1024

    /// Reads one request from the front of `data`. Anything unusual (a body whose length is told two ways, a header with no name) is refused
    /// and not guessed at: a server behind a tunnel must not be made to read a request differently from the tunnel.
    static func parse(_ data: Data) -> HTTPParse {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = data.range(of: separator) else {
            return data.count > maxHeaderBytes ? .invalid(status: 431, reason: "The headers are too long.") : .needMore(sendContinue: false)
        }
        guard end.lowerBound <= maxHeaderBytes else { return .invalid(status: 431, reason: "The headers are too long.") }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid(status: 400, reason: "The headers are not text.") }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard requestLine.count == 3, requestLine[2] == "HTTP/1.1" || requestLine[2] == "HTTP/1.0", requestLine[1].hasPrefix("/") else {
            return .invalid(status: 400, reason: "The request line is not one.")
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex, !line.hasPrefix(" "), !line.hasPrefix("\t") else { return .invalid(status: 400, reason: "A header is not one.") }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let existing = headers[name] {
                guard name != "content-length", name != "transfer-encoding", name != "host", name != "authorization" else { return .invalid(status: 400, reason: "“\(name)” is given twice.") }
                headers[name] = existing + ", " + value
            } else { headers[name] = value }
        }
        let bodyStart = end.upperBound
        let path = String(requestLine[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
        func complete(_ body: Data, consumed: Int) -> HTTPParse {
            .request(HTTPRequest(method: requestLine[0].uppercased(), path: path, headers: headers, body: body), consumed: consumed)
        }

        if let encoding = headers["transfer-encoding"] {
            guard headers["content-length"] == nil, encoding.lowercased() == "chunked" else { return .invalid(status: 400, reason: "That transfer encoding is not supported.") }
            switch chunks(in: data, from: bodyStart) {
            case .invalid: return .invalid(status: 400, reason: "The body is not well formed.")
            case .tooLarge: return .invalid(status: 413, reason: "The body is too large.")
            case .needMore: return .needMore(sendContinue: wantsContinue(headers) && data.endIndex == bodyStart)
            case .done(let body, let consumed): return complete(Data(body), consumed: consumed)
            }
        }
        var length = 0
        if let raw = headers["content-length"] {
            guard let n = Int(raw), n >= 0 else { return .invalid(status: 400, reason: "The length is not a number.") }
            guard n <= maxBodyBytes else { return .invalid(status: 413, reason: "The body is too large.") }
            length = n
        }
        guard data.endIndex - bodyStart >= length else { return .needMore(sendContinue: wantsContinue(headers) && data.endIndex == bodyStart) }
        return complete(Data(data[bodyStart..<bodyStart + length]), consumed: bodyStart - data.startIndex + length)
    }

    private static func wantsContinue(_ headers: [String: String]) -> Bool { headers["expect"]?.lowercased() == "100-continue" }

    private enum Chunked { case needMore, invalid, tooLarge, done(Data, consumed: Int) }

    private static func chunks(in data: Data, from start: Data.Index) -> Chunked {
        var body = Data(), i = start
        let crlf = Data("\r\n".utf8)
        while true {
            guard let lineEnd = data[i...].range(of: crlf) else { return data.endIndex - i > 64 ? .invalid : .needMore }
            guard let sizeText = String(data: data[i..<lineEnd.lowerBound], encoding: .utf8),
                  let size = Int(sizeText.split(separator: ";", maxSplits: 1)[0].trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else { return .invalid }
            i = lineEnd.upperBound
            if size == 0 {   // trailers are read and dropped
                while true {
                    guard let trailerEnd = data[i...].range(of: crlf) else { return .needMore }
                    let empty = trailerEnd.lowerBound == i
                    i = trailerEnd.upperBound
                    if empty { return .done(body, consumed: i - data.startIndex) }
                }
            }
            guard body.count + size <= maxBodyBytes else { return .tooLarge }
            guard data.endIndex - i >= size + 2 else { return .needMore }
            body.append(data[i..<i + size])
            i += size
            guard data[i..<i + 2] == crlf else { return .invalid }
            i += 2
        }
    }
}

/// Which request is answered how. The endpoint takes JSON-RPC by POST, only from a caller that is known, and only from something that is not
/// a web page: a browser sends an `Origin`, and a page on the web must not be able to talk to a server on this Mac.
nonisolated struct MCPHTTPRouter: Sendable {
    static let endpoint = "/mcp"
    static let resourceMetadataPath = "/.well-known/oauth-protected-resource"

    /// What an OAuth client needs to know to sign in: this server's address as the provider's tokens name it, and the provider.
    struct Resource: Equatable, Sendable {
        let resource: String
        let issuer: String
    }

    let server: MCPServer
    /// Who a request is from, by its `Authorization` header.
    let authenticate: @Sendable (_ authorization: String?) async -> MCPAuthResult
    /// The resource and provider to publish, when sign-in by a provider is set up.
    var resource: @Sendable () -> Resource? = { nil }
    /// Told when a request was refused, for the log: why, and who it was, if the token was a good one.
    var onRefusal: @Sendable (_ reason: String, _ subject: String?) -> Void = { _, _ in }

    func respond(to request: HTTPRequest) async -> HTTPResponse {
        let path = request.path.count > 1 && request.path.hasSuffix("/") ? String(request.path.dropLast()) : request.path
        switch path {
        case "/":
            guard request.method == "GET" || request.method == "HEAD" else { return Self.notAllowed("GET, HEAD") }
            return .text(200, "NoahOS MCP server. Connect an MCP client to \(Self.endpoint).\n")
        case Self.resourceMetadataPath, Self.resourceMetadataPath + Self.endpoint:
            guard request.method == "GET" || request.method == "HEAD" else { return Self.notAllowed("GET, HEAD") }
            guard let info = resource() else { return .text(404, "Not found.\n") }
            return .json(200, ["resource": .string(info.resource), "authorization_servers": [.string(info.issuer)], "bearer_methods_supported": ["header"], "resource_name": "NoahOS"])
        case Self.endpoint:
            guard request.method == "POST" else { return Self.notAllowed("POST") }
            if request.headers["origin"] != nil {
                onRefusal("a request from a web page", nil)
                return .json(403, ["error": "Requests from web pages are not accepted."])
            }
            switch await authenticate(request.headers["authorization"]) {
            case .rejected(let reason, let subject, let forbidden):
                // A request that had no token at all is how an OAuth client learns where to sign in, so it is not an event worth showing.
                if reason != MCPAuthResult.noToken { onRefusal(reason, subject) }
                if forbidden { return .json(403, ["error": "This sign-in is not allowed to use this workspace."]) }
                var challenge = "Bearer realm=\"NoahOS\""
                if let info = resource() { challenge += ", resource_metadata=\"\(Self.metadataURL(for: info))\"" }
                return .json(401, ["error": "A valid token is needed."], headers: ["WWW-Authenticate": challenge])
            case .granted(let principal):
                guard request.headers["content-type"]?.lowercased().hasPrefix("application/json") == true else {
                    return .json(415, ["error": "Send the request as application/json."])
                }
                switch await server.handle(request.body, as: principal) {
                case .json(let body): return HTTPResponse(status: 200, headers: ["Content-Type": "application/json"], body: body)
                case .accepted: return HTTPResponse(status: 202)
                }
            }
        default:
            return .text(404, "Not found.\n")
        }
    }

    /// Where the metadata for `info.resource` is: at the host's root, with the resource's path after it (RFC 9728).
    static func metadataURL(for info: Resource) -> String {
        guard let url = URL(string: info.resource), let scheme = url.scheme, let host = url.host else { return info.resource }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)\(resourceMetadataPath)\(url.path == "/" ? "" : url.path)"
    }

    private static func notAllowed(_ allowed: String) -> HTTPResponse { .text(405, "Method not allowed.\n", headers: ["Allow": allowed]) }
}
