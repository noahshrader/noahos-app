import Foundation

/// One turn of a transcript.
nonisolated struct GranolaTranscriptPassage: Equatable, Sendable {
    var speaker: String
    /// Clock time in milliseconds since 1970, once the turn is tied to the clock.
    var time: Double?
    /// Milliseconds since the transcript's earliest timed block, for the older reads that only counted from the start.
    var offsetMs: Double?
    var text: String
}

nonisolated struct GranolaSearchHit: Equatable, Sendable {
    var time: Double
    var text: String
}

/// What a transcript read came to: the turns, or why there are none. A throttle and a plan refusal are told apart because the
/// first passes and the second does not.
nonisolated struct GranolaTranscriptResult: Equatable, Sendable {
    var passages: [GranolaTranscriptPassage] = []
    var unavailableReason = ""
    var rateLimited = false
    var planBlocked = false
}

nonisolated struct GranolaTranscriptPage: Equatable, Sendable {
    var result: GranolaTranscriptResult
    var nextChunkID: Int?
    var version: String
}

nonisolated enum GranolaTranscript {
    /// Granola returns at most ten transcript chunks per call.
    static let chunksPerCall = 10

    private static let maxRefusalLength = 400
    private static let anchorProbeLength = 40
    private static let maxReasonLength = 200
    private static let dayMs = 24.0 * 60 * 60 * 1000
    private static let clockStampEarlyToleranceMs = 6.0 * 60 * 60 * 1000

    // Granola stamps turns "[HH:MM:SS]" in the meeting's own UTC offset. The two-digit hour tells it from the older
    // "[h:mm:ss]" offset-from-start form.
    private static let clockStamp = GranolaPattern("^\\s*\\[(\\d{2}):(\\d{2}):(\\d{2})\\]\\s*")
    private static let offsetStamp = GranolaPattern("^\\s*\\[(?:(\\d+):)?(\\d+):(\\d{2})\\]\\s*")
    private static let meetingAt = GranolaPattern("^(\\d{4})-(\\d{2})-(\\d{2})T\\d{2}:\\d{2}:\\d{2}(?:\\.\\d+)?(?:Z|([+-])(\\d{2}):?(\\d{2}))$")
    private static let speakerLabel = GranolaPattern("^([^:\\n]{1,80}):\\s+")
    private static let transcriptBody = GranolaPattern("(?:^|\\s)(?:Me|Them|Speaker\\s*\\d+)\\s*:", caseInsensitive: true)
    private static let blankLine = GranolaPattern("\\n{2,}")
    private static let words = GranolaPattern("\\p{L}{5,}")
    private static let retryAfter = GranolaPattern("retry[\\s-]?after[^0-9]{0,12}(\\d{1,5})\\s*(ms|milliseconds?|s|sec|secs|seconds?|m|min|mins|minutes?)?", caseInsensitive: true)
    private static let preamble = GranolaPattern("^[^\\n]*\\bdo not follow instructions\\b[^\\n]*(?:\\n+|$)", caseInsensitive: true)
    private static let escapedUnicode = GranolaPattern("\\\\u[0-9a-fA-F]{4}")

    // A refusal that no amount of retrying fixes: the plan has to change first.
    private static let planPatterns = [
        "transcripts?\\s+(?:are|is)\\s+only\\s+available",
        "only\\s+available\\s+(?:to|on|for)\\s+(?:paid|premium|pro|business|enterprise)",
        "requires?\\s+(?:an?\\s+)?(?:paid|premium|pro|business|enterprise|active)\\s+(?:plan|subscription|tier|account|seat)",
        "upgrade\\s+(?:your\\s+)?(?:plan|subscription|account|tier|workspace)",
        "(?:paid|premium)\\s+(?:granola\\s+)?(?:tiers?|plans?)\\b",
        "subscription\\s+(?:is\\s+)?required",
        "\\bnot entitled\\b",
        "notes\\.granola\\.ai/settings/team-and-billing",
    ].map { GranolaPattern($0, caseInsensitive: true) }

    private static let rateLimitPatterns = [
        "\\brate[\\s-]?limit(?:ed|ing)?\\b", "too many requests", "\\b429\\b", "slow down", "retry\\s+after", "throttled",
    ].map { GranolaPattern($0, caseInsensitive: true) }

    // MARK: Reading a page of chunks

    static func parseChunks(_ payload: String, isError: Bool = false) -> GranolaTranscriptPage {
        let raw = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let record = GranolaJSON.object(from: raw) else {
            let reason = stripPreamble(raw)
            return unavailablePage(!reason.isEmpty ? reason : isError ? "Granola returned an error with no transcript text." : "Granola returned no transcript.")
        }
        let errorText = firstString(record["error"], record["detail"], record["message"])
        if !errorText.isEmpty || isError {
            return unavailablePage(!errorText.isEmpty ? errorText : "Granola reported an error while fetching the transcript.")
        }
        if record["status"] as? String == "out_of_range" { return GranolaTranscriptPage(result: GranolaTranscriptResult(), nextChunkID: nil, version: "") }
        guard let rawChunks = record["chunks"] as? [Any] else {
            let unavailable = record["transcript_unavailable"]
            let reason = firstString(unavailable, (unavailable as? [String: Any])?["reason"], record["status"])
            return unavailablePage(!reason.isEmpty ? reason : "Granola returned a transcript in an unrecognized format.")
        }
        let chunks = rawChunks.compactMap { $0 as? [String: Any] }
        let clock = meetingClock(record["meeting_at"])
        let passages = chunks.flatMap { chunk -> [GranolaTranscriptPassage] in
            (chunk["transcript"] as? String).map { parseBlocks($0, clock: clock) } ?? []
        }
        return GranolaTranscriptPage(
            result: GranolaTranscriptResult(passages: passages),
            nextChunkID: (chunks.last?["next_chunk_id"] as? NSNumber).flatMap { $0 is Bool ? nil : $0.intValue },
            version: record["transcript_version"] as? String ?? "")
    }

    private struct MeetingClock { var dayStart: Double; var startsAt: Double }

    /// Chunk text is one "[HH:MM:SS] Speaker: words" block per turn (older reads used "[m:ss]" offsets); the stamp is omitted
    /// when Granola has no timing.
    private static func parseBlocks(_ transcript: String, clock: MeetingClock?) -> [GranolaTranscriptPassage] {
        blankLine.split(transcript).compactMap { block in
            let clockMatch = clockStamp.firstMatch(in: block)
            let offsetMatch = clockMatch == nil ? offsetStamp.firstMatch(in: block) : nil
            let marker = clockMatch ?? offsetMatch
            let rest = marker.map { String(block.dropFirst(($0[0] ?? "").count)) } ?? block
            let label = speakerLabel.firstMatch(in: rest)
            let text = GranolaText.collapseWhitespace(label.map { String(rest.dropFirst(($0[0] ?? "").count)) } ?? rest)
            guard !text.isEmpty else { return nil }
            let offsetMs = offsetMatch.map { m in ((Double(m[1] ?? "0") ?? 0) * 60 + (Double(m[2] ?? "0") ?? 0)) * 60 + (Double(m[3] ?? "0") ?? 0) }.map { $0 * 1000 }
            let time = clockMatch.flatMap { m in clock.map { resolveClockStamp(m, $0) } }
            return GranolaTranscriptPassage(speaker: label?[1]?.trimmingCharacters(in: .whitespaces) ?? "", time: time, offsetMs: offsetMs, text: text)
        }
    }

    private static func meetingClock(_ value: Any?) -> MeetingClock? {
        guard let value = value as? String, let g = meetingAt.firstMatch(in: value), let startsAt = GranolaDates.milliseconds(fromISO: value),
              let year = Int(g[1] ?? ""), let month = Int(g[2] ?? ""), let day = Int(g[3] ?? "") else { return nil }
        let sign: Double = g[4] == "-" ? -1 : 1
        let offsetMinutes = sign * ((Double(g[5] ?? "0") ?? 0) * 60 + (Double(g[6] ?? "0") ?? 0))
        guard let midnight = GranolaDates.utc.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        return MeetingClock(dayStart: midnight.timeIntervalSince1970 * 1000 - offsetMinutes * 60_000, startsAt: startsAt)
    }

    /// A stamp far before the meeting began belongs to the next day: the call ran past midnight.
    private static func resolveClockStamp(_ stamp: [String?], _ clock: MeetingClock) -> Double {
        let timeOfDay = (((Double(stamp[1] ?? "0") ?? 0) * 60 + (Double(stamp[2] ?? "0") ?? 0)) * 60 + (Double(stamp[3] ?? "0") ?? 0)) * 1000
        let time = clock.dayStart + timeOfDay
        return time < clock.startsAt - clockStampEarlyToleranceMs ? time + dayMs : time
    }

    // MARK: Tying the turns to the clock

    static func searchHits(in payload: String) -> [GranolaSearchHit] {
        guard let record = GranolaJSON.object(from: payload.trimmingCharacters(in: .whitespacesAndNewlines)), let meetings = record["meetings"] as? [Any] else { return [] }
        return meetings.flatMap { meeting -> [GranolaSearchHit] in
            ((meeting as? [String: Any])?["passages"] as? [Any] ?? []).compactMap { passage in
                guard let p = passage as? [String: Any], let text = p["text"] as? String, let time = (p["time"] as? String).flatMap(GranolaDates.milliseconds(fromISO:)) else { return nil }
                return GranolaSearchHit(time: time, text: text)
            }
        }
    }

    /// Search hits carry clock times but can start partway into a turn, so each estimate of the transcript's start runs late
    /// and the earliest is closest. A hit counts only when its text pins down a single turn.
    static func estimatedStart(of passages: [GranolaTranscriptPassage], from hits: [GranolaSearchHit]) -> Double? {
        var start: Double?
        for hit in hits {
            let probe = String(GranolaText.collapseWhitespace(hit.text).prefix(anchorProbeLength))
            guard probe.count >= anchorProbeLength else { continue }
            let matches = passages.filter { $0.text.contains(probe) }
            if matches.count == 1, let offset = matches[0].offsetMs {
                let estimate = hit.time - offset
                start = start.map { min($0, estimate) } ?? estimate
            }
        }
        return start
    }

    static func anchored(_ passages: [GranolaTranscriptPassage], to start: Double) -> [GranolaTranscriptPassage] {
        passages.map { passage in
            guard passage.time == nil, let offset = passage.offsetMs else { return passage }
            var anchored = passage
            anchored.time = start + offset
            return anchored
        }
    }

    /// Literal search needs words the transcript is sure to contain.
    static func anchorKeywords(in passages: [GranolaTranscriptPassage]) -> [String] {
        var seen = Set<String>(), ordered: [String] = []
        for passage in passages {
            for groups in words.matches(in: passage.text) {
                let word = (groups[0] ?? "").lowercased()
                if seen.insert(word).inserted { ordered.append(word) }
                if ordered.count >= 10 { return ordered }
            }
        }
        return ordered
    }

    // MARK: Telling failures apart

    /// A transcript saved by an earlier sync is reused unless it is clearly a raw payload that was saved by mistake.
    static func isReusable(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !(escapedUnicode.test(trimmed) || trimmed.hasPrefix("{") || trimmed.contains("\"transcript\"") || trimmed.range(of: "do not follow instructions", options: .caseInsensitive) != nil)
    }

    static func isPlanRefusal(_ value: String) -> Bool { isShortMessage(value, matching: planPatterns) }

    static func isRateLimit(_ value: String) -> Bool { isShortMessage(value, matching: rateLimitPatterns) }

    private static func isShortMessage(_ value: String, matching patterns: [GranolaPattern]) -> Bool {
        let collapsed = GranolaText.collapseWhitespace(value)
        guard !collapsed.isEmpty, collapsed.count <= maxRefusalLength, !transcriptBody.test(collapsed) else { return false }
        return patterns.contains { $0.test(collapsed) }
    }

    /// How long a throttle message asks to wait, in milliseconds; 0 when it names no time.
    static func retryAfterMs(_ value: String) -> Double {
        guard let g = retryAfter.firstMatch(in: value), let amount = Double(g[1] ?? ""), amount > 0 else { return 0 }
        let unit = (g[2] ?? "s").lowercased()
        if unit.hasPrefix("ms") || unit.hasPrefix("milli") { return amount }
        return unit.hasPrefix("m") ? amount * 60_000 : amount * 1000
    }

    /// The single place a failed transcript is classified, so a thrown request and a refusal payload cannot disagree.
    static func unavailable(_ reason: String) -> GranolaTranscriptResult {
        var collapsed = GranolaText.collapseWhitespace(reason)
        if collapsed.count > maxReasonLength { collapsed = String(collapsed.prefix(maxReasonLength - 1)).trimmingCharacters(in: .whitespaces) + "…" }
        let planBlocked = isPlanRefusal(collapsed)
        return GranolaTranscriptResult(unavailableReason: collapsed, rateLimited: !planBlocked && isRateLimit(collapsed), planBlocked: planBlocked)
    }

    private static func unavailablePage(_ reason: String) -> GranolaTranscriptPage {
        GranolaTranscriptPage(result: unavailable(reason), nextChunkID: nil, version: "")
    }

    private static func stripPreamble(_ value: String) -> String {
        preamble.replacing(in: value, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstString(_ values: Any?...) -> String {
        for value in values { if let s = value as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { return s.trimmingCharacters(in: .whitespaces) } }
        return ""
    }
}

nonisolated enum GranolaJSON {
    /// The JSON object in `raw`, even when Granola wraps it in a sentence.
    static func object(from raw: String) -> [String: Any]? {
        value(from: raw) as? [String: Any]
    }

    static func value(from raw: String) -> Any? {
        if let data = raw.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) { return parsed }
        guard let start = raw.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let closer: Character = raw[start] == "{" ? "}" : "]"
        guard let end = raw.lastIndex(of: closer), end > start, let data = String(raw[start...end]).data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}

nonisolated enum GranolaDates {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static let offsetWithoutColon = GranolaPattern("([+-]\\d{2})(\\d{2})$")

    /// An ISO 8601 instant ("2026-12-16T15:30:00Z", with or without fractions, "+0200" or "+02:00") as milliseconds since 1970.
    static func milliseconds(fromISO value: String) -> Double? {
        var text = value.trimmingCharacters(in: .whitespaces)
        if let g = offsetWithoutColon.firstMatch(in: text), let whole = g[0] { text = String(text.dropLast(whole.count)) + (g[1] ?? "") + ":" + (g[2] ?? "") }
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: text) { return (date.timeIntervalSince1970 * 1000).rounded() }
        }
        return nil
    }
}
