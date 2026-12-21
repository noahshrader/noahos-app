import Foundation
import Network

/// The HTTP server on this Mac: a listener on the loopback address only, so nothing on the network reaches it except through a tunnel
/// the person set up. It reads requests (`HTTPParse`), has `MCPHTTPRouter` answer them and closes the connection after each answer.
nonisolated final class MCPHTTPListener: @unchecked Sendable {
    struct StartError: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private let router: MCPHTTPRouter
    private let queue = DispatchQueue(label: "com.noahshrader.NoahOSNotes.mcp")
    private var listener: NWListener?
    private var connections = Set<ObjectIdentifier>()
    private static let maxConnections = 32
    private static let idleSeconds = 30.0

    init(router: MCPHTTPRouter) { self.router = router }

    /// Starts listening on `port` (0 for any free one) and returns the port. Throws if the port is taken or the sandbox refuses.
    func start(port: UInt16) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.first() { continuation.resume(returning: listener.port?.rawValue ?? port) }
                case .failed(let error):
                    if once.first() { continuation.resume(throwing: StartError(reason: "The port \(port) could not be opened: \(error.localizedDescription)")) }
                case .cancelled:
                    if once.first() { continuation.resume(throwing: StartError(reason: "The listener was stopped.")) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool { lock.withLock { defer { done = true }; return !done } }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard connections.count < Self.maxConnections else { connection.cancel(); return }
        connections.insert(id)
        connection.stateUpdateHandler = { [weak self] state in
            if case .cancelled = state { self?.queue.async { self?.connections.remove(id) } }
        }
        connection.start(queue: queue)
        // A connection that never finishes a request is let go.
        let idle = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + Self.idleSeconds, execute: idle)
        receive(on: connection, buffer: Data(), continued: false, idle: idle)
    }

    private func receive(on connection: NWConnection, buffer: Data, continued: Bool, idle: DispatchWorkItem) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer, continued = continued
            if let data { buffer.append(data) }
            switch HTTPParse.parse(buffer) {
            case .request(let request, _):
                idle.cancel()
                Task {
                    let response = await self.router.respond(to: request)
                    self.send(response, on: connection)
                }
            case .invalid(let status, let reason):
                idle.cancel()
                self.send(.text(status, reason + "\n"), on: connection)
            case .needMore(let sendContinue):
                if error != nil || isComplete { idle.cancel(); connection.cancel(); return }
                if sendContinue, !continued {
                    continued = true
                    connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                self.receive(on: connection, buffer: buffer, continued: continued, idle: idle)
            }
        }
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }
}
