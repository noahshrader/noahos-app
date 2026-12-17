#if DEBUG
import Foundation

/// Debug builds and tests only: Granola answered from memory, so a sync can be run and shown without anyone's account.
nonisolated final class GranolaFixtureTools: GranolaTools, @unchecked Sendable {
    var listing = ""
    /// A meeting id and its `<meeting>` element, as `get_meetings` answers it.
    var details: [String: String] = [:]
    /// A meeting id and its transcript text (the blocks of `[HH:MM:SS] Speaker: words`).
    var transcripts: [String: String] = [:]
    var meetingAt: [String: String] = [:]
    /// An attachment id and the blocks Granola answers for it.
    var attachmentBlocks: [String: [GranolaToolBlock]] = [:]
    var transcriptError: String?
    var failListing: Error?
    var calls: [String] = []

    init() {}

    /// Meetings to list and describe, in the order given.
    func serve(_ meetings: [(id: String, xml: String)]) {
        listing = meetings.map(\.xml).joined(separator: "\n")
        for meeting in meetings { details[meeting.id] = meeting.xml }
    }

    func listMeetings(_ range: GranolaTimeRange) async throws -> String {
        calls.append("list:\(range.rawValue)")
        if let failListing { throw failListing }
        return listing
    }

    func meetings(ids: [String]) async throws -> GranolaToolResult {
        calls.append("meetings:\(ids.joined(separator: ","))")
        return GranolaToolResult(text: ids.compactMap { details[$0] }.joined(separator: "\n"))
    }

    func transcriptChunks(meetingID: String, chunkIDs: [Int], version: String) async throws -> GranolaToolResult {
        calls.append("transcript:\(meetingID):\(chunkIDs.first ?? -1)")
        if let transcriptError { return GranolaToolResult(text: transcriptError, isError: true) }
        guard let text = transcripts[meetingID], chunkIDs.first == 0 else { return GranolaToolResult(text: "{\"status\":\"out_of_range\"}") }
        let record: [String: Any] = ["chunks": [["transcript": text]], "meeting_at": meetingAt[meetingID] ?? "2026-12-16T15:30:00Z"]
        return GranolaToolResult(text: String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self))
    }

    func searchTranscripts(meetingID: String, keywords: [String]) async throws -> GranolaToolResult {
        calls.append("search:\(meetingID)")
        return GranolaToolResult(text: "{}")
    }

    func attachments(meetingID: String, ids: [String]) async throws -> GranolaToolResult {
        calls.append("attachments:\(ids.joined(separator: ","))")
        return GranolaToolResult(blocks: ids.flatMap { attachmentBlocks[$0] ?? [] })
    }
}
#endif
