import Foundation
import CryptoKit

/// The connected Granola account, from the sign-in's identity token.
nonisolated struct GranolaAccountIdentity: Codable, Equatable, Sendable {
    var email = ""
    var name = ""

    var isKnown: Bool { !email.trimmingCharacters(in: .whitespaces).isEmpty || !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The email and name an identity token (a JWT) carries; nothing when it carries none or is not a token.
    static func decoding(idToken: String?) -> GranolaAccountIdentity {
        guard let idToken, idToken.split(separator: ".", omittingEmptySubsequences: false).count > 1,
              let data = base64URLData(String(idToken.split(separator: ".", omittingEmptySubsequences: false)[1])),
              let claims = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return GranolaAccountIdentity() }
        func string(_ key: String) -> String { (claims[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let name = string("name")
        return GranolaAccountIdentity(email: string("email"), name: name.isEmpty ? "\(string("given_name")) \(string("family_name"))".trimmingCharacters(in: .whitespaces) : name)
    }

    private static func base64URLData(_ value: String) -> Data? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}

/// What Granola's sign-in hands back. Kept only on this Mac (see `GranolaCredentialStore`).
nonisolated struct GranolaTokens: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var expiresAt: Date?

    /// Read from a token endpoint's JSON answer. Nil when it holds no usable token.
    init?(response: [String: Any], now: Date = Date()) {
        guard let access = (response["access_token"] as? String)?.trimmingCharacters(in: .whitespaces), !access.isEmpty else { return nil }
        accessToken = access
        refreshToken = (response["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        idToken = response["id_token"] as? String
        expiresAt = (response["expires_in"] as? NSNumber).map { now.addingTimeInterval($0.doubleValue) }
    }

    init(accessToken: String, refreshToken: String? = nil, idToken: String? = nil, expiresAt: Date? = nil) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.idToken = idToken; self.expiresAt = expiresAt
    }

    /// A refresh answer often leaves out the refresh token, which stays good: keep the one already held.
    func keepingRefreshToken(of previous: GranolaTokens?) -> GranolaTokens {
        var next = self
        if next.refreshToken == nil { next.refreshToken = previous?.refreshToken }
        if next.idToken == nil { next.idToken = previous?.idToken }
        return next
    }

    /// Whether the access token is out, or about to be (a request must not set out with a token that expires on the way).
    func isExpired(at now: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        expiresAt.map { $0.timeIntervalSince(now) < leeway } ?? false
    }
}

/// Everything the connection to Granola needs, as one record so it is stored, replaced and removed as one.
nonisolated struct GranolaCredentials: Codable, Equatable, Sendable {
    /// The id Granola gave this app when it registered (`GranolaOAuth.registrationRequest`).
    var clientID: String
    /// Where tokens are asked for and renewed, as the server's metadata gave it.
    var tokenEndpoint = ""
    /// Nil once Granola has refused the refresh token: the client is still registered but the person has to sign in again.
    var tokens: GranolaTokens?
    var identity = GranolaAccountIdentity()
    /// Set once the account has matched a meeting Granola left unlabelled (see `GranolaOwnership.resolve`).
    var identityConfirmed = false

    var isConnected: Bool { tokens != nil }

    /// What the person is shown as connected: their email, or their name.
    var accountLabel: String { identity.email.isEmpty ? (identity.name.isEmpty ? "Granola" : identity.name) : identity.email }

    /// Replaces the tokens, learning who the account is from the new identity token. A different account starts unconfirmed.
    mutating func receive(_ new: GranolaTokens) {
        let next = new.keepingRefreshToken(of: tokens)
        let who = GranolaAccountIdentity.decoding(idToken: next.idToken)
        if who.isKnown {
            if who != identity { identityConfirmed = false }
            identity = who
        }
        tokens = next
    }
}

/// Where the connection is kept. The real one is the Keychain; the debug build keeps it in memory.
nonisolated protocol GranolaCredentialStore: AnyObject, Sendable {
    func load() -> GranolaCredentials?
    func save(_ credentials: GranolaCredentials) throws
    func remove()
}

/// OAuth 2.1 with PKCE, as Granola's MCP server asks for it: the app registers itself once, sends the person to Granola's
/// sign-in page and trades the code it gets back for tokens.
nonisolated enum GranolaOAuth {
    static let resource = "https://mcp.granola.ai/mcp"
    static let metadataURL = URL(string: "https://mcp.granola.ai/.well-known/oauth-protected-resource")!
    static let callbackScheme = "noahos"
    static let redirectURI = "noahos://granola-auth"
    static let clientName = "NoahOS"
    /// `mcp` is what the server lists; the rest give an identity token (to know whose meetings are whose) and a refresh token
    /// (to stay connected without signing in again).
    static let scopes = ["mcp", "openid", "email", "profile", "offline_access"]

    /// The body to register this app with, as JSON.
    static func registrationBody() -> Data {
        let body: [String: Any] = [
            "client_name": clientName,
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
            "scope": scopes.joined(separator: " "),
        ]
        return try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    struct PKCE: Equatable, Sendable {
        let verifier: String
        let challenge: String

        init() {
            var generator = SystemRandomNumberGenerator()
            self.init(verifier: Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URL)
        }

        init(verifier: String) {
            self.verifier = verifier
            challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        }
    }

    static func randomState() -> String { Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }).base64URL }

    static func authorizationURL(endpoint: URL, clientID: String, pkce: PKCE, state: String) -> URL? {
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        var items = parts?.queryItems ?? []
        items += [
            ("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirectURI), ("scope", scopes.joined(separator: " ")),
            ("code_challenge", pkce.challenge), ("code_challenge_method", "S256"), ("state", state), ("resource", resource),
        ].map { URLQueryItem(name: $0.0, value: $0.1) }
        parts?.queryItems = items
        return parts?.url
    }

    enum CallbackError: Error, Equatable { case denied(String), stateMismatch, noCode }

    /// The code in the address Granola sent the person back to, after checking it answers this request.
    static func code(fromCallback url: URL, expectingState state: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw CallbackError.denied(value("error_description") ?? error) }
        guard value("state") == state else { throw CallbackError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw CallbackError.noCode }
        return code
    }

    static func tokenBody(code: String, clientID: String, verifier: String) -> Data {
        form([("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirectURI), ("client_id", clientID), ("code_verifier", verifier), ("resource", resource)])
    }

    static func refreshBody(refreshToken: String, clientID: String) -> Data {
        form([("grant_type", "refresh_token"), ("refresh_token", refreshToken), ("client_id", clientID), ("resource", resource)])
    }

    private static func form(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }
}

nonisolated extension Data {
    /// Base64 without padding, with `-` and `_`: what PKCE and JWTs use.
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
