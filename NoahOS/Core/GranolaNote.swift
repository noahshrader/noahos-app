import Foundation

/// How much of a meeting's screenshots could be saved.
nonisolated enum GranolaScreenshotShortfall: Equatable, Sendable { case none, some, all }

nonisolated struct GranolaMeetingNoteInput: Equatable, Sendable {
    var meetingID: String
    var granolaURL: String
    var date: String
    var startTime: String
    var attendees: [String]
    var privateNotes: String
    var summary: String
    /// Rendered transcript Markdown, which may already carry inline screenshots.
    var transcript: String
    /// Screenshots the transcript could not place, listed in their own section.
    var screenshots: [GranolaScreenshot]
    var transcriptMissing: Bool
    var screenshotShortfall: GranolaScreenshotShortfall
}

/// Who the recorder's and the others' turns are attributed to.
nonisolated struct GranolaSpeakerNames: Equatable, Sendable {
    /// The recorder, heard on the microphone.
    var me = ""
    /// The only other attendee; empty when there are several or none are listed.
    var soleOther = ""
}

nonisolated enum GranolaNoteBuilder {
    private static let unattributed = "Them"
    private static let sectionPrefix = "#### "
    private static let nestedPrefix = "##### "
    static let transcriptHeading = "\(sectionPrefix)Transcript"
    static let screenshotsHeading = "\(sectionPrefix)Screenshots"

    /// The two sections that start folded, since each is long, and the keys (`FoldableHeading.key`) the editor saves a fold under.
    private static let foldedSections = [(heading: screenshotsHeading, key: "4|Screenshots|0"), (heading: transcriptHeading, key: "4|Transcript|0")]

    /// The fold keys of the sections `note` has that start folded.
    static func foldedHeadingKeys(in note: String) -> [String] {
        let lines = Set(GranolaText.normalizeLineEndings(note).split(separator: "\n", omittingEmptySubsequences: true).map(String.init))
        return foldedSections.filter { lines.contains($0.heading) }.map(\.key)
    }

    private static let heading = GranolaPattern("^\\s{0,3}#{1,6}\\s+(.*?)\\s*#*\\s*$")
    private static let htmlHeading = GranolaPattern("^\\s*<h[1-6]\\b[^>]*>([\\s\\S]*?)</h[1-6]>\\s*$", caseInsensitive: true)
    private static let listIndent = GranolaPattern("^( +)([-*+]|\\d+[.)]) ")
    private static let setextUnderline = GranolaPattern("^\\s{0,3}(=+|-+)\\s*$")
    private static let blankRuns = GranolaPattern("\\n{2,}")
    private static let manyBlankRuns = GranolaPattern("\\n{3,}")
    private static let anyHeading = GranolaPattern("^#{1,6} ", anchorsMatchLines: true)
    private static let tags = GranolaPattern("<[^>]+>")
    private static let inlineMarkup = GranolaPattern("[\\\\`*_\\[\\]#<>|~=$%^]")
    private static let blockStart = GranolaPattern("^([#>]|[-*+](?=\\s)|\\d+(?=[.)]\\s))")
    private static let remoteAudio = GranolaPattern("^(?:system audio\\b|them$)", caseInsensitive: true)
    private static let recorderLabel = GranolaPattern("^(?:microphone|me)$", caseInsensitive: true)
    private static let othersLabel = GranolaPattern("^(?:system audio|them)$", caseInsensitive: true)
    private static let namedSystemAudio = GranolaPattern("^system audio\\s*\\((.+)\\)$", caseInsensitive: true)
    private static let sectionBreak = GranolaPattern("^#{1,6} ")
    private static let frontmatterID = GranolaPattern("^granola_id:\\s*(.+?)\\s*$", anchorsMatchLines: true)

    // MARK: The note

    static func note(_ input: GranolaMeetingNoteInput) -> String {
        let attendees = input.attendees.map { clean($0) }.filter { !$0.isEmpty }
        let start = input.startTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let details = [
            "- Date: \(inline(input.date, fallback: "Unknown"))",
            start.isEmpty ? nil : "- Time: \(inline(start, fallback: ""))",
            "- Granola: [Open meeting](\(input.granolaURL.trimmingCharacters(in: .whitespacesAndNewlines)))",
            attendees.isEmpty ? "- Attendees: None" : "- Attendees: \(attendees.joined(separator: ", "))",
        ].compactMap { $0 }.joined(separator: "\n")

        // The notice sits above the collapsed sections so a folded transcript cannot hide it.
        let body = [
            "\(sectionPrefix)Details\n\(details)",
            section("Notes", input.privateNotes),
            section("Summary", input.summary),
            unavailableNotice(transcriptMissing: input.transcriptMissing, shortfall: input.screenshotShortfall),
            rawSection("Screenshots", input.screenshots.map(embed).joined(separator: "\n\n")),
            rawSection("Transcript", input.transcript),
        ].compactMap { $0 }.joined(separator: "\n")

        return "\(frontmatter(id: input.meetingID, date: input.date))\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n"
    }

    static func embed(_ shot: GranolaScreenshot) -> String { "![[\(shot.fileName)]]" }

    static func isEmbedded(_ markdown: String, _ shot: GranolaScreenshot) -> Bool {
        GranolaText.normalizeLineEndings(markdown).split(separator: "\n", omittingEmptySubsequences: false).contains { $0 == embed(shot)[...] }
    }

    /// What a sync does with a note: a new one is written; an existing one is refreshed, unless local edits are being kept,
    /// in which case it is left as it is.
    enum Placement: Equatable { case inserted, updated, skippedExisting }

    static func placement(existing: String, preservingLocalEdits: Bool) -> Placement {
        if GranolaText.normalizeLineEndings(existing).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .inserted }
        return preservingLocalEdits ? .skippedExisting : .updated
    }

    // MARK: Transcript

    /// Each screenshot lands after the passage spoken just before it was captured. Without any timed passage there is nowhere
    /// to anchor them, so none are placed.
    static func renderTranscript(_ passages: [GranolaTranscriptPassage], screenshots: [GranolaScreenshot], names: GranolaSpeakerNames) -> (markdown: String, placedIDs: Set<String>) {
        let label = speakerLabeler(for: passages.map(\.speaker), names: names)
        var placed = Set<String>()
        var queue = passages.contains { $0.time != nil } ? screenshots.filter { $0.capturedAt != nil }.sorted { $0.capturedAt! < $1.capturedAt! } : []
        var blocks: [String] = []
        var turn: (speaker: String, texts: [String])?

        func closeTurn() {
            if let turn { blocks.append(renderTurn(speaker: turn.speaker, text: turn.texts.joined(separator: " "))) }
            turn = nil
        }
        func place(before time: Double) {
            while let next = queue.first, (next.capturedAt ?? .infinity) < time {
                queue.removeFirst()
                closeTurn()
                blocks.append("\n\(embed(next))\n")
                placed.insert(next.id)
            }
        }

        for passage in passages {
            if let time = passage.time { place(before: time) }
            let speaker = label(passage.speaker)
            // Consecutive passages join only under a name; "Them" can be several people.
            if let open = turn, open.speaker == speaker, speaker != "", speaker != unattributed {
                turn?.texts.append(passage.text)
            } else {
                closeTurn()
                turn = (speaker, [passage.text])
            }
        }
        closeTurn()
        place(before: .infinity)
        return (manyBlankRuns.replacing(in: blocks.joined(separator: "\n"), with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines), placed)
    }

    /// Only a transcript this renderer produced from a complete fetch is reused; anything older may predate full paging and
    /// is fetched again instead.
    static func isCurrentTranscript(_ stored: String) -> Bool {
        let turns = GranolaText.normalizeLineEndings(stored).split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("![[") }
        return !turns.isEmpty && turns.allSatisfy { $0.hasPrefix("- ") }
    }

    // Granola labels the recorder "Microphone" and everyone else "System audio", naming them when it can. An unnamed turn is
    // only attributed when the meeting has a single other attendee; otherwise "Them" beats naming the wrong person. With no
    // system audio at all the microphone heard a room, not just the recorder.
    private static func speakerLabeler(for raw: [String], names: GranolaSpeakerNames) -> (String) -> String {
        let heard = Set(raw.compactMap(systemAudioName))
        let hasRemoteAudio = raw.contains { remoteAudio.test($0.trimmingCharacters(in: .whitespaces)) }
        let unnamedOther: String = names.soleOther.isEmpty ? unattributed : heard.isEmpty ? names.soleOther : heard.count == 1 ? heard.first! : unattributed
        return { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if recorderLabel.test(trimmed) { return hasRemoteAudio ? (names.me.isEmpty ? "Me" : names.me) : "" }
            if let named = systemAudioName(trimmed) { return named }
            return othersLabel.test(trimmed) ? unnamedOther : trimmed
        }
    }

    private static func systemAudioName(_ label: String) -> String? {
        let name = namedSystemAudio.firstMatch(in: label.trimmingCharacters(in: .whitespaces))?[1]?.trimmingCharacters(in: .whitespaces)
        return name?.isEmpty == false ? name : nil
    }

    /// An unlabelled turn must not open a heading, quote or nested list.
    private static func renderTurn(speaker: String, text: String) -> String {
        speaker.isEmpty ? "- \(blockStart.replacing(in: text, with: "\\\\$1"))" : "- \(escapeInline(speaker)): \(text)"
    }

    /// Speaker labels come from Granola verbatim, so markup in one must not render.
    private static func escapeInline(_ value: String) -> String { inlineMarkup.replacing(in: value, with: "\\\\$0") }

    // MARK: Sections

    private static func frontmatter(id: String, date: String) -> String {
        let date = date.trimmingCharacters(in: .whitespacesAndNewlines)
        return "---\ngranola_id: \(id.trimmingCharacters(in: .whitespacesAndNewlines))\n\(date.isEmpty ? "" : "date: \(date)\n")---\n"
    }

    private static func section(_ title: String, _ body: String) -> String? {
        let normalized = normalizeSectionBody(body)
        return normalized.isEmpty ? nil : "\(sectionPrefix)\(title)\n\(normalized)"
    }

    private static func rawSection(_ title: String, _ body: String) -> String? {
        let normalized = manyBlankRuns.replacing(in: GranolaText.normalizeLineEndings(body), with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : "\(sectionPrefix)\(title)\n\(normalized)"
    }

    private static func unavailableNotice(transcriptMissing: Bool, shortfall: GranolaScreenshotShortfall) -> String? {
        let screenshots = shortfall == .all ? "screenshots" : shortfall == .some ? "some screenshots" : ""
        let missing = [transcriptMissing ? "Transcript" : "", screenshots].filter { !$0.isEmpty }.joined(separator: " and ")
        guard let first = missing.first else { return nil }
        return "*\(first.uppercased())\(missing.dropFirst()) not available from Granola.*"
    }

    /// Granola's own headings become small ones inside the note's sections, so they never compete with the note's structure.
    private static func normalizeSectionBody(_ value: String) -> String {
        let source = GranolaText.normalizeLineEndings(clean(value)).components(separatedBy: "\n")
        var lines: [String] = []
        var index = 0
        while index < source.count {
            let line = source[index]
            let next = index + 1 < source.count ? source[index + 1] : ""
            if !line.trimmingCharacters(in: .whitespaces).isEmpty, setextUnderline.test(next) {
                lines.append("\(nestedPrefix)\(line.trimmingCharacters(in: .whitespaces))")
                index += 2
                continue
            }
            lines.append(normalizeLine(line))
            index += 1
        }
        let body = blankRuns.replacing(in: lines.joined(separator: "\n"), with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return anyHeading.replacing(in: body, with: nestedPrefix)
    }

    private static func normalizeLine(_ line: String) -> String {
        if let text = heading.firstMatch(in: line)?[1]?.trimmingCharacters(in: .whitespaces), !text.isEmpty { return "\(nestedPrefix)\(text)" }
        if let inner = htmlHeading.firstMatch(in: line)?[1] {
            let text = GranolaText.collapseWhitespace(tags.replacing(in: inner, with: " "))
            if !text.isEmpty { return "\(nestedPrefix)\(clean(text))" }
        }
        if let indent = listIndent.firstMatch(in: line)?[1] {
            return String(repeating: "\t", count: max(1, indent.count / 2)) + line.drop(while: { $0 == " " })
        }
        return line
    }

    private static func clean(_ value: String) -> String { GranolaText.decodeEntities(value) }

    private static func inline(_ value: String, fallback: String) -> String {
        let normalized = clean(value).trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? clean(fallback) : normalized
    }

    // MARK: Reading a note back

    static func transcriptSection(of content: String) -> String { section(titled: transcriptHeading, in: content) }

    static func screenshotsSection(of content: String) -> String { section(titled: screenshotsHeading, in: content) }

    private static func section(titled heading: String, in content: String) -> String {
        let lines = GranolaText.normalizeLineEndings(content).components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: heading) else { return "" }
        let body = lines[(start + 1)...].prefix { !sectionBreak.test($0) }
        return body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The meeting a note was written for, from its front matter.
    static func meetingID(inNote content: String) -> String? {
        let text = GranolaText.normalizeLineEndings(content)
        guard text.hasPrefix("---"), let closing = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else { return nil }
        let block = String(text[text.startIndex..<closing.lowerBound])
        guard let value = frontmatterID.firstMatch(in: block)?[1] else { return nil }
        let id = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).trimmingCharacters(in: .whitespaces)
        return id.isEmpty ? nil : id
    }

    /// A file name for a meeting's note: nothing that breaks a path or a `[[link]]`.
    static func fileName(forTitle title: String) -> String {
        var name = title.replacingOccurrences(of: "\\", with: "-").replacingOccurrences(of: "/", with: "-")
        name = String(name.filter { !":*?\"<>|#^[]".contains($0) })
        name = GranolaText.collapseWhitespace(name)
        name = String(name.drop(while: { $0 == "." || $0.isWhitespace }))
        return String(name.prefix(180)).trimmingCharacters(in: .whitespaces)
    }
}
