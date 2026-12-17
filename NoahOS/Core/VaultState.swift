import Foundation

/// Where daily notes go and what they start from. The defaults match how this vault is laid out; a vault can override
/// them in its state file.
nonisolated struct DailyNoteSettings: Codable, Equatable, Sendable {
    /// Folder for a new daily note. `{yyyy}` is the current year, so the folder changes by itself every January.
    var folder = "{yyyy}"
    /// Vault-relative path of the Markdown file a new daily note is copied from. A missing template means a blank note.
    var template: String? = "Resources/Templates/Day Template.md"

    init(folder: String = "{yyyy}", template: String? = "Resources/Templates/Day Template.md") {
        self.folder = folder; self.template = template
    }

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? folder
        template = try c.decodeIfPresent(String.self, forKey: .template) ?? template
    }
}

/// The app's own settings for one vault: things the files do not carry. Stored beside the notes, in
/// `.noahos/state.json`, so they travel with the vault. Everything is keyed by vault-relative path.
nonisolated struct VaultState: Codable, Equatable, Sendable {
    var version = 1
    var pins: [String] = []
    /// Sort order per folder path. The empty path holds the order used everywhere else (All Notes, tags).
    var sortByFolder: [String: NoteSort] = [:]
    var dailyNote = DailyNoteSettings()

    init() {}

    /// Lenient: a missing key keeps its default and a sort order this version does not know is dropped, so one odd
    /// entry never resets everything else.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? version
        pins = try c.decodeIfPresent([String].self, forKey: .pins) ?? pins
        let sorts = try c.decodeIfPresent([String: String].self, forKey: .sortByFolder) ?? [:]
        sortByFolder = sorts.compactMapValues(NoteSort.init(rawValue:))
        dailyNote = try c.decodeIfPresent(DailyNoteSettings.self, forKey: .dailyNote) ?? dailyNote
    }

    func sort(forFolder path: String) -> NoteSort { sortByFolder[path] ?? sortByFolder[""] ?? .modified }

    mutating func setSort(_ sort: NoteSort, forFolder path: String) { sortByFolder[path] = sort }

    mutating func togglePin(_ id: String) {
        if let i = pins.firstIndex(of: id) { pins.remove(at: i) } else { pins.append(id) }
    }

    /// A pin follows its note when the note is renamed, and goes when the note is deleted.
    mutating func renamed(_ old: String, to new: String) { pins = pins.map { $0 == old ? new : $0 } }
    mutating func removed(_ id: String) { pins.removeAll { $0 == id } }
}

nonisolated enum VaultStateFile {
    static func url(in root: URL) -> URL { root.appendingPathComponent(".noahos/state.json") }

    /// What the file holds, or defaults if there is none. A file that is there but is not valid JSON is set aside as
    /// `state.unreadable-<time>.json` rather than being overwritten later, and `recovered` says so. A file that cannot
    /// be read at all (no permission, not downloaded) throws, so the caller does not replace it with defaults.
    static func load(from root: URL) throws -> (state: VaultState, recovered: Bool) {
        let file = url(in: root)
        guard FileManager.default.fileExists(atPath: file.path) else { return (VaultState(), false) }
        var coordError: NSError?
        var read: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: file, options: [], error: &coordError) { u in
            read = Result { try Data(contentsOf: u) }
        }
        if let coordError { throw coordError }
        let data = try read!.get()
        if let state = try? JSONDecoder().decode(VaultState.self, from: data) { return (state, false) }
        let aside = file.deletingLastPathComponent().appendingPathComponent("state.unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        return (VaultState(), true)
    }

    static func save(_ state: VaultState, to root: URL) throws {
        let file = url(in: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(state)
        var coordError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { failure = error }
        }
        if let error = coordError ?? failure { throw error }
    }
}

nonisolated enum DailyNote {
    /// `2026-12-16`
    static func name(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Vault-relative path of the daily note for `date`, e.g. `2026/2026-12-16.md`.
    /// The folder setting cannot point outside the vault: empty, `.` and `..` parts are dropped.
    static func path(for date: Date, settings: DailyNoteSettings, calendar: Calendar = .current) -> String {
        let name = name(for: date, calendar: calendar)
        let folder = settings.folder.replacingOccurrences(of: "{yyyy}", with: String(name.prefix(4)))
            .split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
        return (folder.isEmpty ? "" : folder + "/") + name + ".md"
    }
}
