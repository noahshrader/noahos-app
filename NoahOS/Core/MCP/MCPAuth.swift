import Foundation

/// The sign-in provider (WorkOS, Auth0, any OAuth server that publishes its keys) that AI tools such as ChatGPT and Claude sign in with, set up in
/// the workspace's settings. The provider only says who someone is; whether that someone may use this workspace is `allowedSubjects`, which is the person's
/// own list, because a provider that lets anyone sign up would otherwise let anyone in.
nonisolated struct MCPOAuthSettings: Codable, Equatable, Sendable {
    /// The provider's address, as it names itself in its tokens (`https://example.authkit.app`).
    var issuer = ""
    /// What the provider puts in its tokens as who they are for, if that is not this server's public address (WorkOS gives a token its environment's
    /// client ID unless the address is registered with it). Tokens for either are taken.
    var audience = ""
    /// Who may use the workspace: the `sub` of a signed-in person, as the provider says it. Empty lets nobody in.
    var allowedSubjects: [String] = []
    /// What a signed-in connection may do.
    var scope: MCPScope = .contribute

    var isConfigured: Bool { MCPOAuth.normalized(issuer) != nil }
}

/// The outcome of asking who a request is from.
nonisolated enum MCPAuthResult: Equatable, Sendable {
    /// The reason when a request carried no token at all: how an OAuth client learns where to sign in, so not a refusal worth recording.
    static let noToken = "no token"

    case granted(MCPPrincipal)
    /// Not let in. `forbidden` is a token that is good but belongs to someone who is not allowed (403); otherwise the caller must
    /// authenticate (401). `subject` is who it was, for the person to allow.
    case rejected(reason: String, subject: String?, forbidden: Bool)
}

nonisolated enum MCPOAuth {
    /// `text` as an issuer, without a trailing slash, if it is an address a provider can have: HTTPS (or this Mac, for trying).
    static func normalized(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let host = url.host, url.query == nil, url.fragment == nil else { return nil }
        guard url.scheme == "https" || (url.scheme == "http" && (host == "127.0.0.1" || host == "localhost")) else { return nil }
        return s
    }

    /// The name to show for the client a token was issued to: ChatGPT and Claude are known by their addresses.
    static func label(forClient client: String?) -> String {
        let lower = client?.lowercased() ?? ""
        if lower.contains("chatgpt.com") || lower.contains("openai.com") { return "ChatGPT" }
        if lower.contains("claude.ai") || lower.contains("anthropic.com") { return "Claude" }
        if let host = client.flatMap({ URL(string: $0)?.host }) { return host }
        return client?.isEmpty == false ? client! : "OAuth client"
    }
}

/// Fetches a provider's published keys and checks its tokens against them. The keys are kept for an hour and asked for again, at most once a
/// minute, when a token names one that is not held, so that a provider rotating its keys does not need a restart.
actor MCPOAuthAuthenticator {
    typealias Fetch = @Sendable (URL) async throws -> Data

    private let settings: @Sendable () -> MCPOAuthSettings
    private let audiences: @Sendable () -> Set<String>
    private let fetch: Fetch
    private let now: @Sendable () -> Date

    private var keys: [String: JWK] = [:]
    private var keysIssuer = ""
    private var keysFetched: Date?
    private var lastAttempt: Date?
    private static let lifetime: TimeInterval = 3600, retry: TimeInterval = 60

    init(settings: @escaping @Sendable () -> MCPOAuthSettings, audiences: @escaping @Sendable () -> Set<String>,
         fetch: @escaping Fetch = MCPOAuthAuthenticator.download, now: @escaping @Sendable () -> Date = { Date() }) {
        self.settings = settings
        self.audiences = audiences
        self.fetch = fetch
        self.now = now
    }

    static let download: Fetch = { url in
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// Who a request is from, by its `Authorization` header.
    func authenticate(header: String?) async -> MCPAuthResult {
        guard let header, !header.isEmpty else { return .rejected(reason: MCPAuthResult.noToken, subject: nil, forbidden: false) }
        let parts = header.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return .rejected(reason: "the token is not a bearer token", subject: nil, forbidden: false) }
        return await authenticate(parts[1].trimmingCharacters(in: .whitespaces))
    }

    func authenticate(_ token: String) async -> MCPAuthResult {
        let config = settings()
        guard let issuer = MCPOAuth.normalized(config.issuer) else { return .rejected(reason: "no sign-in provider is set in Settings", subject: nil, forbidden: false) }
        let wanted = audiences()
        guard !wanted.isEmpty else { return .rejected(reason: "the public address is not set in Settings, so the token’s audience cannot be checked", subject: nil, forbidden: false) }
        guard JWT.parse(token) != nil else { return .rejected(reason: JWT.Failure.malformed.reason, subject: nil, forbidden: false) }

        for attempt in 0..<2 {
            if keysIssuer != issuer { keys = [:]; keysFetched = nil; keysIssuer = issuer }
            let stale = keysFetched.map { now().timeIntervalSince($0) > Self.lifetime } ?? true
            if stale || attempt == 1 {
                if let error = await refreshKeys(issuer: issuer, force: attempt == 1) { if keys.isEmpty { return .rejected(reason: error, subject: nil, forbidden: false) } }
            }
            switch JWT.verify(token, keys: keys, issuer: issuer, audiences: wanted, now: now()) {
            case .success(let claims):
                let subject = claims["sub"]?.string ?? ""
                guard config.allowedSubjects.contains(subject) else {
                    return .rejected(reason: "sign-in by “\(subject)” is not allowed yet: allow it in Settings if it is you", subject: subject, forbidden: true)
                }
                let client = claims["client_id"]?.string ?? claims["azp"]?.string
                return .granted(MCPPrincipal(label: MCPOAuth.label(forClient: client), scope: config.scope))
            case .failure(.unknownKey) where attempt == 0:
                continue   // a key may have been added since: ask once more
            case .failure(let failure):
                return .rejected(reason: failure.reason, subject: nil, forbidden: false)
            }
        }
        return .rejected(reason: JWT.Failure.malformed.reason, subject: nil, forbidden: false)
    }

    /// Reads the provider's keys; the reason it could not, if it could not.
    private func refreshKeys(issuer: String, force: Bool) async -> String? {
        if force, let last = lastAttempt, now().timeIntervalSince(last) < Self.retry { return nil }
        lastAttempt = now()
        for path in ["/.well-known/oauth-authorization-server", "/.well-known/openid-configuration"] {
            guard let url = URL(string: issuer + path), let data = try? await fetch(url), let document = JSONValue.parse(data),
                  document["issuer"]?.string.flatMap(MCPOAuth.normalized) == issuer,   // a provider's document must name itself (RFC 8414)
                  let jwksURI = document["jwks_uri"]?.string.flatMap(URL.init(string:)), MCPOAuth.normalized(jwksURI.absoluteString) != nil,
                  let set = try? await fetch(jwksURI) else { continue }
            let found = JWK.keys(in: set)
            guard !found.isEmpty else { return "the provider publishes no usable keys" }
            keys = found
            keysFetched = now()
            return nil
        }
        return "the provider’s keys could not be read from \(issuer)"
    }
}
