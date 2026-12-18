import Foundation

/// Small text helpers the Granola parsers share.
nonisolated enum GranolaText {
    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "hellip": "…", "mdash": "—", "ndash": "–",
        "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“",
    ]
    private static let entity = GranolaPattern("&(#x?[0-9a-f]+|[a-z][a-z0-9]*);", caseInsensitive: true)

    /// Granola sends HTML-escaped text: `&amp;`, `&#39;`, `&#x2019;`. An entity this does not know is left as written.
    static func decodeEntities(_ value: String) -> String {
        let text = value.replacingOccurrences(of: "\u{00A0}", with: " ")
        guard text.contains("&") else { return text }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for match in entity.regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let whole = ns.substring(with: match.range)
            let body = ns.substring(with: match.range(at: 1))
            out += decode(body) ?? whole
            cursor = NSMaxRange(match.range)
        }
        return out + ns.substring(from: cursor)
    }

    private static func decode(_ body: String) -> String? {
        guard body.hasPrefix("#") else { return namedEntities[body.lowercased()] }
        let digits = body.dropFirst()
        let isHex = digits.first == "x" || digits.first == "X"
        guard let code = UInt32(isHex ? digits.dropFirst() : digits, radix: isHex ? 16 : 10), code > 0, let scalar = Unicode.Scalar(code) else { return nil }
        return String(Character(scalar))
    }

    static func collapseWhitespace(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func normalizeLineEndings(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

/// A regular expression with the groups handed back as strings, for the parsers that read Granola's text payloads.
nonisolated struct GranolaPattern: @unchecked Sendable {
    let regex: NSRegularExpression

    init(_ pattern: String, caseInsensitive: Bool = false, anchorsMatchLines: Bool = false) {
        var options: NSRegularExpression.Options = []
        if caseInsensitive { options.insert(.caseInsensitive) }
        if anchorsMatchLines { options.insert(.anchorsMatchLines) }
        regex = try! NSRegularExpression(pattern: pattern, options: options)   // the patterns are constants in this file
    }

    /// The groups of each match, whole match first; a group that did not take part is `nil`.
    func matches(in text: String) -> [[String?]] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { i in match.range(at: i).location == NSNotFound ? nil : ns.substring(with: match.range(at: i)) }
        }
    }

    func firstMatch(in text: String) -> [String?]? {
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<match.numberOfRanges).map { i in match.range(at: i).location == NSNotFound ? nil : ns.substring(with: match.range(at: i)) }
    }

    func test(_ text: String) -> Bool { firstMatch(in: text) != nil }

    /// The text between the matches.
    func split(_ text: String) -> [String] {
        let ns = text as NSString
        var parts: [String] = []
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            parts.append(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            cursor = NSMaxRange(match.range)
        }
        return parts + [ns.substring(from: cursor)]
    }

    /// Every match replaced by `template` (`$1` for a group, `\\` for a backslash, as `NSRegularExpression` reads it).
    func replacing(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }
}

nonisolated struct GranolaParticipant: Equatable, Sendable {
    var name: String
    var email: String
    var organization: String
    var isCreator: Bool
}

nonisolated struct GranolaAttachmentListing: Equatable, Sendable {
    var id: String
    /// Seconds after the meeting's first screenshot, or nil when Granola gave none.
    var offsetSeconds: Int?
}

/// One meeting as Granola's `list_meetings` and `get_meetings` describe it.
nonisolated struct GranolaMeetingSummary: Equatable, Sendable {
    var id: String
    var title: String
    var date: String
    /// Whether the person who is connected recorded it; nil when Granola does not say.
    var capturedByMe: Bool?
    var participants: [GranolaParticipant]
    var privateNotes: String
    var summary: String
    var attachments: [GranolaAttachmentListing]
    var attachmentCount: Int
}

/// Granola answers in a light XML: `<meeting id=… title=… meeting_at=…><known_participants>…</known_participants>…</meeting>`.
nonisolated enum GranolaPayload {
    private static let meeting = GranolaPattern("<meeting\\s+([^>]*)>([\\s\\S]*?)</meeting>")
    private static let attribute = GranolaPattern("([A-Za-z_][\\w.:-]*)\\s*=\\s*\"([^\"]*)\"")
    private static let attachmentsSection = GranolaPattern("<attachments\\b[^>]*>([\\s\\S]*?)</attachments>")
    private static let attachment = GranolaPattern("<attachment\\s+([^>]*?)/?>")
    private static let clockOffset = GranolaPattern("^(?:(\\d+):)?(\\d+):(\\d{2})$")
    private static let participantBreak = GranolaPattern(",\\s*(?=[A-Z])")
    private static let angleBrackets = GranolaPattern("<[^>]+>")
    private static let emailInBrackets = GranolaPattern("<([^>]+)>")
    private static let organization = GranolaPattern("^(.+?)\\s+from\\s+(.+)$")

    static func meetings(in payload: String) -> [GranolaMeetingSummary] {
        meeting.matches(in: payload).compactMap { groups in
            let attributes = tagAttributes(groups[1] ?? "")
            let body = groups[2] ?? ""
            guard let id = attributes["id"]?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
            let date = attributes["meeting_at"].flatMap { $0.isEmpty ? nil : $0 } ?? attributes["date"] ?? ""
            return GranolaMeetingSummary(
                id: id, title: attributes["title"] ?? "", date: date,
                capturedByMe: optionalBool(attributes["captured_by_me"]),
                participants: knownParticipants(tag("known_participants", in: body)),
                privateNotes: tag("private_notes", in: body), summary: tag("summary", in: body),
                attachments: attachmentListings(in: body), attachmentCount: count(attributes["attachment_count"]))
        }
    }

    static func attachmentListings(in body: String) -> [GranolaAttachmentListing] {
        guard let section = attachmentsSection.firstMatch(in: body)?[1] else { return [] }
        return attachment.matches(in: section).compactMap { groups in
            let attributes = tagAttributes(groups[1] ?? "")
            guard let id = attributes["id"]?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
            return GranolaAttachmentListing(id: id, offsetSeconds: offsetSeconds(attributes["at"]))
        }
    }

    /// `1:02:03` or `2:03`, as seconds.
    private static func offsetSeconds(_ value: String?) -> Int? {
        guard let value, let g = clockOffset.firstMatch(in: value.trimmingCharacters(in: .whitespaces)),
              let minutes = Int(g[2] ?? ""), let seconds = Int(g[3] ?? "") else { return nil }
        return (Int(g[1] ?? "") ?? 0) * 3600 + minutes * 60 + seconds
    }

    private static func count(_ value: String?) -> Int {
        guard let parsed = Int((value ?? "").trimmingCharacters(in: .whitespaces)), parsed > 0 else { return 0 }
        return parsed
    }

    static func tagAttributes(_ raw: String) -> [String: String] {
        var attributes: [String: String] = [:]
        for groups in attribute.matches(in: raw) { if let name = groups[1] { attributes[name] = groups[2] ?? "" } }
        return attributes
    }

    static func optionalBool(_ value: String?) -> Bool? {
        switch value?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "true": true
        case "false": false
        default: nil
        }
    }

    /// The text inside `<name>…</name>`, trimmed; empty when the tag is not there.
    static func tag(_ name: String, in content: String) -> String {
        GranolaPattern("<\(name)>\\s*([\\s\\S]*?)\\s*</\(name)>").firstMatch(in: content)?[1]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// `Ada Lovelace from Analytical <ada@example.com> (note creator), Charles Babbage <cb@example.com>`
    static func knownParticipants(_ value: String) -> [GranolaParticipant] {
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        let entries = participantBreak.split(value)
        return entries.compactMap { entry in
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            let email = emailInBrackets.firstMatch(in: trimmed)?[1]?.trimmingCharacters(in: .whitespaces) ?? ""
            let isCreator = trimmed.contains("(note creator)")
            var name = angleBrackets.replacing(in: trimmed, with: "").replacingOccurrences(of: "(note creator)", with: "").trimmingCharacters(in: .whitespaces)
            var org = ""
            if let g = organization.firstMatch(in: name), let who = g[1] {
                name = who.trimmingCharacters(in: .whitespaces)
                org = (g[2] ?? "").trimmingCharacters(in: .whitespaces)
            }
            return name.isEmpty && email.isEmpty ? nil : GranolaParticipant(name: name, email: email, organization: org, isCreator: isCreator)
        }
    }

    /// `get_meetings` leaves out what `list_meetings` knew (who recorded it, how many screenshots): carry it over.
    static func carryingListingFields(_ details: [GranolaMeetingSummary], from listed: [GranolaMeetingSummary]) -> [GranolaMeetingSummary] {
        let listedByID = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return details.map { meeting in
            var merged = meeting
            merged.capturedByMe = meeting.capturedByMe ?? listedByID[meeting.id]?.capturedByMe
            merged.attachmentCount = max(meeting.attachmentCount, listedByID[meeting.id]?.attachmentCount ?? 0)
            return merged
        }
    }
}
