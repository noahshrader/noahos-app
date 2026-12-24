import Foundation

/// How the Mac speaks to the cloud functions: one POST of JSON for each operation. A fake stands in for it in tests.
nonisolated protocol CloudTransport: Sendable {
    func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data)
}

nonisolated struct CloudError: LocalizedError, Equatable, Sendable {
    let message: String
    var errorDescription: String? { message }
}

/// The real one: HTTPS to `<server>/api/sync/<operation>`, with the device token. It never follows a redirect (the token must not go anywhere else).
nonisolated struct URLSessionCloudTransport: CloudTransport {
    let server: URL
    let token: String

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    /// The address as the person typed it, if it is one the token may be sent to: HTTPS (or this Mac, for trying).
    static func serverURL(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let host = url.host, url.query == nil, url.fragment == nil, url.user == nil else { return nil }
        guard url.scheme == "https" || (url.scheme == "http" && (host == "127.0.0.1" || host == "localhost")) else { return nil }
        return url
    }

    func post(_ operation: String, body: Data) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: server.appendingPathComponent("api/sync/\(operation)"), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudError(message: "The cloud did not answer.") }
        return (http.statusCode, data)
    }
}
