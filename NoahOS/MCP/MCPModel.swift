import Foundation
import Observation
import os

/// AI tools connecting to this workspace over MCP: whether the server runs and who may use it. What they may see and write, the sign-in
/// provider, who is allowed and the public address are the workspace's (`WorkspaceState.mcp`, so a new Mac has them); whether the server runs on
/// this Mac, and its port, are this Mac's.
///
/// The server is only on while it is turned on and a workspace is open. It listens on this Mac's loopback address and nowhere else: reaching it
/// from outside takes a tunnel the person sets up, and a signed-in, allowed person on every request.
@MainActor @Observable final class MCPModel {
    static let defaultPort: UInt16 = 47821
    /// `publicURLKey` and `oauthKey` are where this Mac kept those two before they moved into the workspace's settings: read once, to carry them over.
    private static let enabledKey = "mcp.enabled", publicURLKey = "mcp.publicURL", portKey = "mcp.port", oauthKey = "mcp.oauth"

    let store: WorkspaceStore
    private let oauthBox = Locked(MCPOAuthSettings())
    private let audienceBox = Locked<Set<String>>([])
    private let resourceBox = Locked<MCPHTTPRouter.Resource?>(nil)
    private let logger = Logger(subsystem: "com.noahshrader.NoahOSNotes", category: "mcp")

    private(set) var isRunning = false
    private(set) var port: UInt16 = MCPModel.defaultPort
    /// Why it is not running, if it should be.
    private(set) var problem: String?

    /// The sign-ins that were refused because nobody had allowed them (this run's only: the allow list itself is the workspace's).
    private(set) var refusedSubjects: [String] = []

    @ObservationIgnored private var listener: MCPHTTPListener?
    @ObservationIgnored private var runningRoot: URL?

    init(store: WorkspaceStore) {
        self.store = store
        let stored = UserDefaults.standard.integer(forKey: Self.portKey)
        if stored > 0, stored < 65536 { port = UInt16(stored) }
        #if DEBUG
        configureForDebug()
        #endif
        syncOAuth()
    }

    // MARK: Settings

    var settings: MCPSettings { store.state.mcp }
    /// The provider ChatGPT-style clients sign in with, from the workspace's settings.
    var oauth: MCPOAuthSettings { settings.provider }
    var hasWorkspace: Bool { store.workspaceURL != nil }
    var isEnabled: Bool { !debugForcesOff && (UserDefaults.standard.bool(forKey: Self.enabledKey) || debugForcesOn) }
    var publicURL: String {
        #if DEBUG
        // `-devMCPPublicURL <address>` (Debug builds): the address of a temporary tunnel, without changing the saved one.
        if let address = LaunchArguments.value(after: "-devMCPPublicURL") { return address }
        #endif
        return settings.publicURL
    }

    /// The address to give a provider, once a tunnel makes the server reachable: the public address with the server's endpoint; nil while there is none.
    var publicEndpoint: String? {
        let trimmed = publicURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let base = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        return base.hasSuffix(MCPHTTPRouter.endpoint) ? base : base + MCPHTTPRouter.endpoint
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        reconcile()
    }

    func setPublicURL(_ text: String) {
        change { $0.publicURL = text }
        syncOAuth()
    }

    // MARK: Provider sign-in

    func changeOAuth(_ edit: (inout MCPOAuthSettings) -> Void) {
        var next = oauth
        edit(&next)
        guard next != oauth else { return }
        change { $0.provider = next }
        syncOAuth()
    }

    /// Lets in the person a refused sign-in was by.
    func allow(subject: String) {
        changeOAuth { if !$0.allowedSubjects.contains(subject) { $0.allowedSubjects.append(subject) } }
        refusedSubjects.removeAll { $0 == subject }
    }

    /// What the server's threads read: the provider, who its tokens must be for, and what to publish to a client that wants to sign in.
    private func syncOAuth() {
        oauthBox.set(oauth)
        var audiences = Set<String>()
        if let endpoint = publicEndpoint {
            audiences.insert(endpoint)
            audiences.insert(String(endpoint.dropLast(MCPHTTPRouter.endpoint.count)))
        }
        let extra = oauth.audience.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { audiences.insert(extra) }
        audienceBox.set(audiences)
        resourceBox.set(publicEndpoint.flatMap { endpoint in MCPOAuth.normalized(oauth.issuer).map { MCPHTTPRouter.Resource(resource: endpoint, issuer: $0) } })
    }

    func change(_ edit: @escaping (inout MCPSettings) -> Void) { store.updateState { edit(&$0.mcp) } }

    // MARK: Running

    /// Starts or stops the server to match the setting and the workspace: called when the setting changes and when a workspace is opened.
    func reconcile() {
        let root = store.workspaceURL
        if isEnabled, let root {
            if isRunning, runningRoot == root { return }
            stop()
            start(root: root)
        } else {
            stop()
        }
    }

    func workspaceOpened() {
        carryOverDeviceSettings()
        syncOAuth()
        reconcile()
    }

    /// The workspace's settings changed (here, or from another Mac through iCloud): what the server reads follows them.
    func settingsChanged() { syncOAuth() }

    /// The provider and the public address used to be this Mac's. If the workspace has none and this Mac has them, they go into the workspace once
    /// (and are forgotten here), so the next Mac to open the workspace has them; a workspace that has them is never overwritten.
    private func carryOverDeviceSettings() {
        let defaults = UserDefaults.standard
        let oldProvider = defaults.data(forKey: Self.oauthKey).flatMap { try? JSONDecoder().decode(MCPOAuthSettings.self, from: $0) }
        let oldURL = defaults.string(forKey: Self.publicURLKey) ?? ""
        guard hasWorkspace, oldProvider != nil || !oldURL.isEmpty else { return }
        if let oldProvider, oldProvider != MCPOAuthSettings(), settings.provider == MCPOAuthSettings() { change { $0.provider = oldProvider } }
        if !oldURL.isEmpty, settings.publicURL.isEmpty { change { $0.publicURL = oldURL } }
        defaults.removeObject(forKey: Self.oauthKey)
        defaults.removeObject(forKey: Self.publicURLKey)
    }

    private func start(root: URL) {
        problem = nil
        let store = self.store
        let workspace = MCPWorkspace(
            root: root,
            index: { await MainActor.run { store.index } },
            settings: { await MainActor.run { store.state.mcp } },
            didWrite: { await MainActor.run { store.reload() } },
            now: { Date() })
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let server = MCPServer(workspace: workspace, serverVersion: version, onEvent: { MCPLog.append($0) })
        let oauthBox = self.oauthBox, audienceBox = self.audienceBox, resourceBox = self.resourceBox
        let provider = MCPOAuthAuthenticator(settings: { oauthBox.get() }, audiences: { audienceBox.get() })
        var router = MCPHTTPRouter(server: server, authenticate: { await provider.authenticate(header: $0) },
                                   resource: { resourceBox.get() },
                                   onRefusal: { [weak self] reason, subject in Task { @MainActor in self?.recordRefusal(reason, subject: subject) } })
        #if DEBUG
        if CommandLine.arguments.contains("-devMCPOpen") {   // Debug builds only, for trying a provider against a workspace of invented notes
            router = MCPHTTPRouter(server: server, authenticate: { _ in .granted(MCPPrincipal(label: "Open (debug)", scope: .contribute)) })
        }
        #endif
        let listener = MCPHTTPListener(router: router)
        self.listener = listener
        runningRoot = root
        let wanted = port
        Task {
            do {
                let actual = try await listener.start(port: wanted)
                guard self.listener === listener else { listener.stop(); return }
                port = actual
                isRunning = true
                logger.info("MCP server listening on 127.0.0.1:\(actual)")
            } catch {
                guard self.listener === listener else { return }
                self.listener = nil
                runningRoot = nil
                problem = error.localizedDescription
            }
        }
    }

    private func stop() {
        listener?.stop()
        listener = nil
        runningRoot = nil
        isRunning = false
    }

    private func recordRefusal(_ reason: String, subject: String?) {
        MCPLog.append(MCPEvent(date: Date(), connection: "—", tool: "refused", summary: "Refused: \(reason)", isError: true))
        if let subject, !oauth.allowedSubjects.contains(subject), !refusedSubjects.contains(subject) { refusedSubjects.append(subject) }
    }

    /// A value the server's threads read and the model changes.
    final class Locked<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value
        init(_ value: Value) { self.value = value }
        func set(_ new: Value) { lock.withLock { value = new } }
        func get() -> Value { lock.withLock { value } }
    }

    // MARK: Debug

    /// `-devCloudLive` runs the app on a disposable workspace: the Mac's own MCP server must not serve it behind the person's tunnel.
    private var debugForcesOff: Bool {
        #if DEBUG
        CommandLine.arguments.contains("-devCloudLive")
        #else
        false
        #endif
    }

    private var debugForcesOn: Bool {
        #if DEBUG
        CommandLine.arguments.contains("-devMCP")
        #else
        false
        #endif
    }

    #if DEBUG
    /// `-devMCP` (Debug builds) runs the server without Settings: `-devMCPPort <n>` (default any free port), `-devMCPPublicURL <address>` for
    /// the address of a temporary tunnel, and `-devMCPOpen` for a server that lets anyone in (to try a provider against invented notes: never
    /// with a workspace that matters).
    private func configureForDebug() {
        let args = CommandLine.arguments
        guard args.contains("-devMCP") else { return }
        port = LaunchArguments.value(after: "-devMCPPort").flatMap { UInt16($0) } ?? 0
    }
    #endif
}
