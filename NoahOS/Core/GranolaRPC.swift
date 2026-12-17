import Foundation

/// Reading what Granola's MCP server answers: JSON-RPC, as plain JSON or as a server-sent event stream.
nonisolated enum GranolaRPC {
    /// The message that answers request `id`: the body when it is JSON (one message, or a batch), or the matching event when it
    /// is a stream. Without an id (or none matching) the first message that is an answer.
    static func answer(in data: Data, contentType: String, id: Int?) -> [String: Any]? {
        let candidates: [[String: Any]]
        if contentType.lowercased().contains("text/event-stream") {
            candidates = events(in: String(decoding: data, as: UTF8.self)).compactMap { GranolaJSON.object(from: $0) }
        } else {
            let parsed = try? JSONSerialization.jsonObject(with: data)
            candidates = (parsed as? [[String: Any]]) ?? (parsed as? [String: Any]).map { [$0] } ?? []
        }
        return candidates.first { ($0["id"] as? Int) == id } ?? candidates.first { $0["result"] != nil || $0["error"] != nil }
    }

    /// The `data:` of each event in a server-sent event stream; an event's lines are joined with newlines.
    static func events(in stream: String) -> [String] {
        GranolaText.normalizeLineEndings(stream).components(separatedBy: "\n\n").compactMap { event in
            let lines = event.components(separatedBy: "\n").compactMap { line -> String? in
                guard line.hasPrefix("data:") else { return nil }
                let value = line.dropFirst(5)
                return String(value.hasPrefix(" ") ? value.dropFirst() : value)
            }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }
    }

    /// A `tools/call` result: its text and image blocks in order (other kinds are not used) and whether the tool said it failed.
    static func toolResult(from result: [String: Any]) -> GranolaToolResult {
        let blocks = (result["content"] as? [[String: Any]] ?? []).compactMap { entry -> GranolaToolBlock? in
            switch entry["type"] as? String {
            case "text": (entry["text"] as? String).map { .text($0) }
            case "image": (entry["data"] as? String).map { .image(data: $0, mimeType: entry["mimeType"] as? String ?? "image/png") }
            default: nil
            }
        }
        return GranolaToolResult(blocks: blocks, isError: result["isError"] as? Bool == true)
    }
}
