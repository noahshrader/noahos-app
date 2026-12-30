import Foundation

/// One block of a tool's answer: Granola sends a screenshot as an image block followed by a text block describing it.
nonisolated enum GranolaToolBlock: Equatable, Sendable {
    case text(String)
    case image(data: String, mimeType: String)
}

nonisolated struct GranolaToolResult: Equatable, Sendable {
    var text: String
    var isError: Bool
    /// Text and image blocks in the order they came, since an image's description follows it.
    var blocks: [GranolaToolBlock]

    init(text: String, isError: Bool = false, blocks: [GranolaToolBlock]? = nil) {
        self.text = text; self.isError = isError; self.blocks = blocks ?? [.text(text)]
    }

    init(blocks: [GranolaToolBlock], isError: Bool = false) {
        self.blocks = blocks; self.isError = isError
        text = blocks.compactMap { if case .text(let t) = $0 { t } else { nil } }.joined(separator: "\n")
    }
}

/// A screenshot saved in the workspace, ready to embed.
nonisolated struct GranolaScreenshot: Equatable, Sendable {
    var id: String
    /// Milliseconds since 1970.
    var capturedAt: Double?
    var fileName: String
}

nonisolated struct GranolaReceivedAttachment: Equatable, Sendable {
    var id: String
    var capturedAt: Double?
    var mimeType: String
    var data: String
    /// Granola flags thumbnail-sized or likely blank captures as not worth showing.
    var lowQuality: Bool
}

nonisolated struct GranolaAttachmentResponse: Equatable, Sendable {
    var received: [GranolaReceivedAttachment]
    var leftOutIDs: [String]
}

nonisolated enum GranolaScreenshots {
    /// Granola caps `get_meeting_attachment` at five attachment ids per call.
    static let batchSize = 5

    private static let fileName = GranolaPattern("^granola-(\\d{8}T\\d{6}Z)-([0-9a-f]{8})(?: \\d+)?\\.[a-z]+$", caseInsensitive: true)

    /// The capture time rides in the file name so a later sync can place a saved image in the transcript without downloading
    /// it again.
    static func fileName(attachmentID: String, capturedAt: Double, mimeType: String) -> String {
        let date = Date(timeIntervalSince1970: capturedAt / 1000)
        let c = GranolaDates.utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
        let kind = mimeType.hasPrefix("image/") ? String(mimeType.dropFirst(6)) : mimeType
        let ext = mimeType == "image/jpeg" ? "jpg" : (kind.isEmpty ? "png" : kind)
        return "granola-\(stamp)-\(shortID(attachmentID)).\(ext)"
    }

    static func parseFileName(_ name: String) -> (shortID: String, capturedAt: Double)? {
        guard let g = fileName.firstMatch(in: name), let stamp = g[1], let short = g[2] else { return nil }
        let chars = Array(stamp)
        func part(_ range: Range<Int>) -> Int { Int(String(chars[range])) ?? 0 }
        guard let date = GranolaDates.utc.date(from: DateComponents(year: part(0..<4), month: part(4..<6), day: part(6..<8), hour: part(9..<11), minute: part(11..<13), second: part(13..<15))) else { return nil }
        return (short.lowercased(), date.timeIntervalSince1970 * 1000)
    }

    static func shortID(_ attachmentID: String) -> String {
        String(attachmentID.filter { $0.isHexDigit }.prefix(8)).lowercased()
    }

    static func parseResponse(_ blocks: [GranolaToolBlock]) -> GranolaAttachmentResponse {
        var received: [GranolaReceivedAttachment] = []
        var leftOut: [String] = []
        var pending: (data: String, mimeType: String)?
        for block in blocks {
            switch block {
            case .image(let data, let mimeType):
                pending = (data, mimeType)
            case .text(let text):
                if let metadata = GranolaJSON.object(from: text) {
                    leftOut += (metadata["left_out_attachment_ids"] as? [Any] ?? []).compactMap { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } }
                    if let id = metadata["attachment_id"] as? String, !id.isEmpty, let image = pending, !isSet(metadata["error"]) {
                        received.append(GranolaReceivedAttachment(
                            id: id, capturedAt: (metadata["captured_at"] as? String).flatMap(GranolaDates.milliseconds(fromISO:)),
                            mimeType: image.mimeType, data: image.data, lowQuality: isSet(metadata["image_quality_notice"])))
                    }
                }
                pending = nil
            }
        }
        return GranolaAttachmentResponse(received: received, leftOutIDs: leftOut)
    }

    /// JavaScript truthiness, which is what the field's presence meant to the plugin: a non-empty string, a number but zero.
    private static func isSet(_ value: Any?) -> Bool {
        switch value {
        case nil, is NSNull: false
        case let s as String: !s.isEmpty
        case let b as Bool: b
        case let n as NSNumber: n.doubleValue != 0
        default: true
        }
    }

    /// Listings carry only an offset from the first screenshot, so any one known capture time anchors the rest of the
    /// meeting's screenshots.
    static func captureTimes(listings: [GranolaAttachmentListing], known: [String: Double]) -> [String: Double] {
        var resolved = known
        guard let anchor = listings.first(where: { $0.offsetSeconds != nil && known[$0.id] != nil }),
              let anchorOffset = anchor.offsetSeconds, let anchorTime = known[anchor.id] else { return resolved }
        let first = anchorTime - Double(anchorOffset) * 1000
        for listing in listings where resolved[listing.id] == nil {
            if let offset = listing.offsetSeconds { resolved[listing.id] = first + Double(offset) * 1000 }
        }
        return resolved
    }
}
