import AppKit
import AuthenticationServices

/// What the model needs of Granola: the sign-in, and the tools a sync asks for. The real one is `GranolaService`; the debug
/// build answers from memory (`FakeGranola`).
@MainActor protocol GranolaBackend: AnyObject {
    /// The connection, or nil when not signed in.
    var credentials: GranolaCredentials? { get }
    /// Signs in through Granola's page in the browser. Throws `GranolaConnectError.cancelled` if the person closes it.
    func connect() async throws
    func disconnect()
    /// The tools for one sync. Throws `GranolaReconnectNeeded` when the sign-in is no longer good.
    func tools() async throws -> GranolaTools
    /// The account has matched a meeting, so its identity can be trusted from now on.
    func confirmIdentity()
}

enum GranolaConnectError: LocalizedError, Equatable {
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: "Connecting to Granola was cancelled."
        case .failed(let reason): reason
        }
    }
}

/// The real connection: Granola's own sign-in page (OAuth with PKCE, through the system's web authentication session), tokens kept in
/// the Keychain and renewed when they run out, and the MCP client the sync talks through.
@MainActor final class GranolaService: NSObject, GranolaBackend, ASWebAuthenticationPresentationContextProviding {
    private let store: GranolaCredentialStore
    private(set) var credentials: GranolaCredentials?
    private var authentication: ASWebAuthenticationSession?
    /// A renewal in progress, so two requests that are both refused share one.
    private var renewal: Task<String, Error>?

    init(store: GranolaCredentialStore = KeychainGranolaCredentialStore()) {
        self.store = store
        credentials = store.load()
    }

    // MARK: Connecting

    func connect() async throws {
        let metadata = try await Self.discover()
        let clientID = try await Self.register(at: metadata.registration)
        let pkce = GranolaOAuth.PKCE()
        let state = GranolaOAuth.randomState()
        guard let address = GranolaOAuth.authorizationURL(endpoint: metadata.authorization, clientID: clientID, pkce: pkce, state: state) else {
            throw GranolaConnectError.failed("Granola’s sign-in address could not be made.")
        }
        let callback = try await signIn(at: address)
        let code: String
        do { code = try GranolaOAuth.code(fromCallback: callback, expectingState: state) }
        catch GranolaOAuth.CallbackError.denied(let reason) { throw GranolaConnectError.failed("Granola did not allow the connection: \(reason)") }
        catch { throw GranolaConnectError.failed("Granola’s answer did not match this sign-in. Try connecting again.") }

        let answer = try await Self.post(metadata.token, GranolaOAuth.tokenBody(code: code, clientID: clientID, verifier: pkce.verifier), form: true)
        guard let tokens = GranolaTokens(response: answer) else {
            throw GranolaConnectError.failed((answer["error_description"] as? String) ?? "Granola did not give a sign-in. Try connecting again.")
        }
        var fresh = GranolaCredentials(clientID: clientID, tokenEndpoint: metadata.token.absoluteString)
        if let previous = credentials { fresh.identity = previous.identity; fresh.identityConfirmed = previous.identityConfirmed }   // the same account is still the same account
        fresh.receive(tokens)
        try save(fresh)
    }

    func disconnect() {
        renewal?.cancel(); renewal = nil
        store.remove()
        credentials = nil
    }

    func confirmIdentity() {
        guard var current = credentials, !current.identityConfirmed else { return }
        current.identityConfirmed = true
        try? save(current)
    }

    private func save(_ new: GranolaCredentials) throws {
        try store.save(new)
        credentials = new
    }

    // MARK: Tokens

    func tools() async throws -> GranolaTools {
        guard let current = credentials, current.isConnected else { throw GranolaReconnectNeeded(reason: "Connect your Granola account in Settings first.") }
        if current.tokens?.isExpired() == true { _ = try await renewedToken() }
        return GranolaMCPClient(
            tokens: GranolaTokenSource(current: { try await self.accessToken() }, renewed: { try await self.renewedToken() }),
            clientVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
    }

    private func accessToken() async throws -> String {
        guard let tokens = credentials?.tokens else { throw GranolaReconnectNeeded(reason: "Connect your Granola account in Settings first.") }
        return tokens.isExpired() ? try await renewedToken() : tokens.accessToken
    }

    /// A new access token from the refresh token. If Granola refuses the refresh token the sign-in is over: the tokens are
    /// dropped (so the next sync does not try again) and the person is asked to connect again.
    private func renewedToken() async throws -> String {
        if let renewal { return try await renewal.value }
        let task = Task { @MainActor [self] () -> String in
            defer { renewal = nil }
            guard var current = credentials, let refresh = current.tokens?.refreshToken, let endpoint = URL(string: current.tokenEndpoint) else {
                throw GranolaReconnectNeeded(reason: "Granola’s sign-in expired and could not renew itself. Reconnect your account in Settings.")
            }
            let answer: [String: Any]
            do { answer = try await Self.post(endpoint, GranolaOAuth.refreshBody(refreshToken: refresh, clientID: current.clientID), form: true) }
            catch let error as GranolaHTTPError where (400..<500).contains(error.status) { answer = [:] }   // refused, not unreachable
            guard let tokens = GranolaTokens(response: answer) else {
                current.tokens = nil
                try? save(current)
                throw GranolaReconnectNeeded(reason: "Granola refused to renew the sign-in. Reconnect your account in Settings.")
            }
            current.receive(tokens)
            try save(current)
            return tokens.accessToken
        }
        renewal = task
        return try await task.value
    }

    // MARK: The web sign-in

    private func signIn(at url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callback: .customScheme(GranolaOAuth.callbackScheme)) { [weak self] callback, error in
                Task { @MainActor in self?.authentication = nil }
                if let callback { continuation.resume(returning: callback) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { continuation.resume(throwing: GranolaConnectError.cancelled) }
                else { continuation.resume(throwing: GranolaConnectError.failed(error?.localizedDescription ?? "Granola’s sign-in did not finish.")) }
            }
            session.presentationContextProvider = self
            authentication = session
            if !session.start() {
                authentication = nil
                continuation.resume(throwing: GranolaConnectError.failed("The sign-in page could not be opened."))
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }

    // MARK: Granola's OAuth server

    private struct Endpoints { var authorization: URL; var token: URL; var registration: URL }

    /// Where to register, sign in and ask for tokens, from the server's published metadata.
    private static func discover() async throws -> Endpoints {
        let resource = try await get(GranolaOAuth.metadataURL)
        guard let server = (resource["authorization_servers"] as? [String])?.first, !server.isEmpty else {
            throw GranolaConnectError.failed("Granola did not say where to sign in.")
        }
        let base = server.hasSuffix("/") ? String(server.dropLast()) : server
        guard let url = URL(string: base + "/.well-known/oauth-authorization-server") else { throw GranolaConnectError.failed("Granola’s sign-in address is not valid.") }
        let metadata = try await get(url)
        func endpoint(_ key: String) throws -> URL {
            guard let text = metadata[key] as? String, let url = URL(string: text), url.scheme == "https" else { throw GranolaConnectError.failed("Granola’s sign-in is missing its \(key.replacingOccurrences(of: "_", with: " ")).") }
            return url
        }
        return Endpoints(authorization: try endpoint("authorization_endpoint"), token: try endpoint("token_endpoint"), registration: try endpoint("registration_endpoint"))
    }

    private static func register(at url: URL) async throws -> String {
        let answer = try await post(url, GranolaOAuth.registrationBody(), form: false)
        guard let id = answer["client_id"] as? String, !id.isEmpty else { throw GranolaConnectError.failed("Granola did not accept this app’s registration.") }
        return id
    }

    private static func get(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await run(request)
    }

    private static func post(_ url: URL, _ body: Data, form: Bool) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(form ? "application/x-www-form-urlencoded" : "application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await run(request)
    }

    private static func run(_ request: URLRequest) async throws -> [String: Any] {
        let (data, raw) = try await URLSession.shared.data(for: request)
        let status = (raw as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            throw GranolaHTTPError(status: status, detail: (object["error_description"] as? String) ?? (object["error"] as? String) ?? "")
        }
        return object
    }
}
