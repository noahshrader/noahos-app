import Foundation

/// A sign-in Granola no longer accepts: the person has to connect again.
nonisolated struct GranolaReconnectNeeded: Error, LocalizedError, Equatable, Sendable {
    let reason: String
    var errorDescription: String? { reason }
}

/// A meeting's date as a note shows it, in the Mac's own time zone.
nonisolated struct GranolaMeetingDate: Equatable, Sendable {
    var isoDate: String
    var startTime: String
    /// Milliseconds since 1970; nil when the date had no time of day to know it by.
    var timestamp: Double?

    private static let renderedTime = GranolaPattern("\\d{1,2}:\\d{2}\\s*[AP]M", caseInsensitive: true)

    /// `meeting_at` is an ISO instant; the older `date` carried a rendered time ("Dec 16, 2026 3:30 PM").
    static func parse(_ value: String, timeZone: TimeZone = .current) -> GranolaMeetingDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let ms = GranolaDates.milliseconds(fromISO: text) {
            let date = Date(timeIntervalSince1970: ms / 1000)
            return GranolaMeetingDate(isoDate: format(date, "yyyy-MM-dd", timeZone), startTime: format(date, "h:mm a", timeZone), timestamp: ms)
        }
        let rendered = renderedTime.firstMatch(in: text)?[0]
        for pattern in ["yyyy-MM-dd", "MMM d, yyyy h:mm a", "MMMM d, yyyy h:mm a", "MMM d, yyyy", "MMMM d, yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = pattern
            if let date = formatter.date(from: text) {
                return GranolaMeetingDate(isoDate: format(date, "yyyy-MM-dd", timeZone), startTime: rendered ?? "", timestamp: pattern.contains("h:mm") ? date.timeIntervalSince1970 * 1000 : nil)
            }
        }
        return nil
    }

    private static func format(_ date: Date, _ pattern: String, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// The vault's side of a sync: finding the notes already written, writing new and refreshed ones, and keeping screenshots.
/// A note that is already there is only replaced if it still holds what was just read (`NoteWriter`), so an edit made in
/// the meantime is never overwritten; a new note never replaces anything.
nonisolated struct GranolaMeetingFiles: Sendable {
    let root: URL
    /// Vault-relative, spelled as the folder is on disk (see `resolvedFolder`).
    let folder: String

    init(root: URL, folder: String) {
        self.root = root
        self.folder = Self.resolvedFolder(folder, in: root)
    }

    /// `path` with each part spelled as the folder on disk is, when one is there under another capitalization: the vault's
    /// notes are known by their path as it is on disk, so a note written under the wrong spelling would not be found.
    static func resolvedFolder(_ path: String, in root: URL) -> String {
        var resolved: [String] = []
        var directory = root
        for part in path.split(separator: "/").map(String.init) {
            let existing = (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.first { $0.compare(part, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            resolved.append(existing ?? part)
            directory.appendPathComponent(existing ?? part)
        }
        return resolved.joined(separator: "/")
    }

    struct NoteIndex {
        /// Vault-relative path of the note written for each meeting.
        var byMeetingID: [String: String] = [:]
        /// Every note path in the folder, lowercased, to keep a new note from taking an existing one's name.
        var occupied: Set<String> = []
    }

    /// The notes in the meetings folder (and below it), by the meeting each was written for.
    func index() -> NoteIndex {
        var index = NoteIndex()
        let base = folder.isEmpty ? root : root.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(atPath: base.path) else { return index }
        while let relative = walker.nextObject() as? String {
            let name = (relative as NSString).lastPathComponent
            if name.hasPrefix(".") { walker.skipDescendants(); continue }
            guard name.lowercased().hasSuffix(".md") else { continue }
            let path = folder.isEmpty ? relative : folder + "/" + relative
            index.occupied.insert(path.lowercased())
            guard let (data, _) = NoteWriter.read(root.appendingPathComponent(path)),
                  let id = GranolaNoteBuilder.meetingID(inNote: String(decoding: data, as: UTF8.self)) else { continue }
            if index.byMeetingID[id] == nil { index.byMeetingID[id] = path }   // two notes for one meeting: the first is synced, the other left alone
        }
        return index
    }

    /// A new note's path: the meeting's title, then with its date, then with a number, until it is not taken.
    func newPath(title: String, meetingID: String, isoDate: String, occupied: inout Set<String>) -> String {
        let base = GranolaNoteBuilder.fileName(forTitle: title).isEmpty ? meetingID : GranolaNoteBuilder.fileName(forTitle: title)
        func path(_ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }
        let tag = isoDate.isEmpty ? meetingID : isoDate
        var candidate = path("\(base).md")
        if occupied.contains(candidate.lowercased()) { candidate = path("\(base) (\(tag)).md") }
        var counter = 2
        while occupied.contains(candidate.lowercased()) { candidate = path("\(base) (\(tag)) (\(counter)).md"); counter += 1 }
        occupied.insert(candidate.lowercased())
        return candidate
    }

    /// What a note holds now, and the state to expect when replacing it.
    func read(_ path: String) -> (text: String, state: DiskState)? {
        NoteWriter.read(root.appendingPathComponent(path)).map { (String(decoding: $0.data, as: UTF8.self), $0.state) }
    }

    /// Writes a note: a new one is created (never over a file), an existing one is replaced only if it is still as `expecting`.
    func write(_ content: String, to path: String, replacing expected: DiskState?, created: Date?) throws {
        let url = root.appendingPathComponent(path)
        let data = Data(content.utf8)
        if let expected {
            _ = try NoteWriter.save(data, to: url, expecting: expected.sha256)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .withoutOverwriting)
        if let created { try? FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path) }
    }

    // MARK: Screenshots

    struct SavedScreenshot: Equatable, Sendable { var fileName: String; var capturedAt: Double }

    /// The screenshots already in the vault's attachments folder, by the short id in their name.
    func savedScreenshots() -> [String: SavedScreenshot] {
        let folder = root.appendingPathComponent(VaultOperations.attachmentFolder)
        var saved: [String: SavedScreenshot] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            if let parsed = GranolaScreenshots.parseFileName(name) { saved[parsed.shortID] = SavedScreenshot(fileName: name, capturedAt: parsed.capturedAt) }
        }
        return saved
    }

    /// Saves a picture under `name` in the attachments folder and returns the name it has: one already there with that name
    /// (the same capture, saved before) is kept.
    func saveScreenshot(_ data: Data, named name: String, capturedAt: Double) throws -> String {
        let folder = root.appendingPathComponent(VaultOperations.attachmentFolder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .withoutOverwriting)
            try? FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: capturedAt / 1000)], ofItemAtPath: url.path)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {}
        return name
    }
}
