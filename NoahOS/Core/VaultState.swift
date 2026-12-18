import Foundation

/// Where daily notes go and what they start from. The defaults match how this vault is laid out; a vault can override
/// them in its state file.
nonisolated struct DailyNoteSettings: Codable, Equatable, Sendable {
    /// Folder for a new daily note. `{yyyy}` is the current year, so the folder changes by itself every January.
    var folder = "{yyyy}"
    /// Vault-relative path of the Markdown file a new daily note is copied from. A missing template means a blank note.
    var template: String? = "Resources/Templates/Day Template.md"
    /// Whether a day's note is made, pinned and the last one unpinned by itself (`DailiesModel`), and the last year's folder moved
    /// away when a year ends. (⌘D makes today's note whether or not this is on.)
    var enabled = false
    /// The day (`2026-12-16`) whose note the app last pinned: the one to unpin when the day is over. Only that one: a daily note the
    /// person pinned themselves is never unpinned.
    var pinnedDay: String?

    init(folder: String = "{yyyy}", template: String? = "Resources/Templates/Day Template.md", enabled: Bool = false, pinnedDay: String? = nil) {
        self.folder = folder; self.template = template; self.enabled = enabled; self.pinnedDay = pinnedDay
    }

    private enum CodingKeys: String, CodingKey { case folder, template, enabled, pinnedDay }

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? folder
        if c.contains(.template) { template = try c.decodeIfPresent(String.self, forKey: .template) }   // `null` is no template, a missing key the default
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        pinnedDay = try c.decodeIfPresent(String.self, forKey: .pinnedDay) ?? pinnedDay
    }

    /// No template is written as `null`, so that it is not read back as the default one.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(folder, forKey: .folder)
        try c.encode(template, forKey: .template)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(pinnedDay, forKey: .pinnedDay)
    }
}

/// The app's own settings for one vault: things the files do not carry. Stored beside the notes, in
/// `.noahos/state.json`, so they travel with the vault. Everything is keyed by vault-relative path.
nonisolated struct VaultState: Codable, Equatable, Sendable {
    var version = 1
    var pins: [String] = []
    /// Sort order per folder path. The empty path holds the default (`defaultSort`): the order of every folder without one of its own, and of
    /// All Notes and the tags, which have no folder to give it.
    var sortByFolder: [String: NoteSort] = [:]
    /// The order folders were dragged into in the sidebar: for each parent folder path (the empty path is the top level),
    /// its subfolders' names in order. A folder that is not listed follows the listed ones, in natural order.
    var folderOrder: [String: [String]] = [:]
    /// The headings folded in each note, by note path, as `FoldableHeading.key`s: what was folded stays folded the next time
    /// the note is opened, here or on another device the vault syncs to.
    var folds: [String: [String]] = [:]
    /// The folders opened in the sidebar, by path: they stay open the next time, here or on another device the vault syncs to.
    var expandedFolders: [String] = []
    var dailyNote = DailyNoteSettings()
    var granola = GranolaSettings()
    var goals = GoalsSettings()
    var feed = FeedSettings()

    init() {}

    /// Lenient: a missing key keeps its default and a sort order this version does not know is dropped, so one odd
    /// entry never resets everything else.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? version
        pins = try c.decodeIfPresent([String].self, forKey: .pins) ?? pins
        let sorts = try c.decodeIfPresent([String: String].self, forKey: .sortByFolder) ?? [:]
        sortByFolder = sorts.compactMapValues(NoteSort.init(rawValue:))
        folderOrder = try c.decodeIfPresent([String: [String]].self, forKey: .folderOrder) ?? folderOrder
        folds = try c.decodeIfPresent([String: [String]].self, forKey: .folds) ?? folds
        expandedFolders = try c.decodeIfPresent([String].self, forKey: .expandedFolders) ?? expandedFolders
        dailyNote = try c.decodeIfPresent(DailyNoteSettings.self, forKey: .dailyNote) ?? dailyNote
        granola = (try? c.decodeIfPresent(GranolaSettings.self, forKey: .granola)) ?? granola
        goals = (try? c.decodeIfPresent(GoalsSettings.self, forKey: .goals)) ?? goals
        feed = (try? c.decodeIfPresent(FeedSettings.self, forKey: .feed)) ?? feed
    }

    func isExpanded(_ folder: String) -> Bool { expandedFolders.contains(folder) }

    /// Opens or closes a folder in the sidebar. Kept sorted, so the file only changes when the set does.
    mutating func setExpanded(_ folder: String, _ expanded: Bool) {
        var set = Set(expandedFolders)
        if expanded { set.insert(folder) } else { set.remove(folder) }
        expandedFolders = set.sorted()
    }

    func sort(forFolder path: String) -> NoteSort { sortByFolder[path] ?? defaultSort }

    /// The sort of every folder the person has not sorted themselves: Settings chooses it, and sorting All Notes or a tag changes it too.
    var defaultSort: NoteSort {
        get { sortByFolder[""] ?? .modified }
        set { sortByFolder[""] = newValue }
    }

    mutating func setSort(_ sort: NoteSort, forFolder path: String) { sortByFolder[path] = sort }

    /// The sort of the place the sidebar shows (All Notes when there is none).
    func sort(for place: SidebarItem?) -> NoteSort { sort(forFolder: (place ?? .allNotes).sortKey) }
    mutating func setSort(_ sort: NoteSort, for place: SidebarItem?) { setSort(sort, forFolder: (place ?? .allNotes).sortKey) }

    /// `folders` (the scan's natural order) with every level in the order the person dragged it into.
    func ordered(_ folders: [FolderNode], parent: String = "") -> [FolderNode] {
        let saved = folderOrder[parent] ?? []
        let rank = Dictionary(saved.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return folders.enumerated().sorted {   // listed folders by their saved position, the others after them as scanned
            (rank[$0.element.name] ?? saved.count, $0.offset) < (rank[$1.element.name] ?? saved.count, $1.offset)
        }.map { var node = $0.element; node.children = node.children.map { ordered($0, parent: node.id) }; return node }
    }

    /// A drag in the sidebar: `names` are the folders at one level as shown, `source` and `destination` as a list's
    /// move gives them. Only that level's order changes, and it is saved in full.
    mutating func moveFolders(in parent: String, names: [String], from source: IndexSet, to destination: Int) {
        let moving = source.map { names[$0] }
        var rest = names.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        rest.insert(contentsOf: moving, at: destination - source.filter { $0 < destination }.count)
        folderOrder[parent] = rest
    }

    /// A level's folders put in order by name, A to Z or Z to A (numbers as numbers, as the notes are), and that order saved in full:
    /// the same as if they had been dragged there, and they can be dragged from it.
    mutating func sortFolders(in parent: String, names: [String], ascending: Bool) {
        let sorted = names.sorted(by: naturalOrder)
        folderOrder[parent] = ascending ? sorted : sorted.reversed()
    }

    /// A folder moved from `old` to `new` (its path, with everything below it): pins, per-folder sort and order, and the
    /// daily note's folder and template follow it. In its old parent's saved order it is gone.
    mutating func movedFolder(from old: String, to new: String) {
        func follow(_ path: String) -> String { FolderPath.afterMoving(path, from: old, to: new) }
        pins = pins.map(follow)
        sortByFolder = Dictionary(sortByFolder.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        folderOrder = Dictionary(folderOrder.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        folds = Dictionary(folds.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        expandedFolders = expandedFolders.map(follow)
        folderOrder[FolderPath.parent(of: old)]?.removeAll { $0 == FolderPath.name(of: old) }
        dailyNote.folder = follow(dailyNote.folder)
        dailyNote.template = dailyNote.template.map(follow)
        granola.meetingsFolder = follow(granola.meetingsFolder)
        goals.progressNote = follow(goals.progressNote)
        goals.plannerFolder = follow(goals.plannerFolder)
        feed.folder = follow(feed.folder)
    }

    /// `name` takes position `index` among `names` (the folders at one level as shown, without it), and that level's
    /// order is saved in full.
    mutating func placeFolder(_ name: String, in parent: String, among names: [String], at index: Int) {
        var order = names.filter { $0 != name }
        order.insert(name, at: min(max(index, 0), order.count))
        folderOrder[parent] = order
    }

    mutating func togglePin(_ id: String) {
        if let i = pins.firstIndex(of: id) { pins.remove(at: i) } else { pins.append(id) }
    }

    func foldedHeadings(in id: String) -> Set<String> { Set(folds[id] ?? []) }

    /// What is folded in the note. A note with nothing folded has no entry.
    mutating func setFoldedHeadings(_ keys: Set<String>, in id: String) { folds[id] = keys.isEmpty ? nil : keys.sorted() }

    /// A pin, a note's folds and the note the Goals view reads follow it when the note is renamed; the first two go when it is deleted.
    mutating func renamed(_ old: String, to new: String) {
        pins = pins.map { $0 == old ? new : $0 }
        folds[new] = folds.removeValue(forKey: old)
        if goals.progressNote == old { goals.progressNote = new }
    }

    /// `path` is the note of `day` (`2026-12-16`), the one pinned for it, at the top of the pins, and the note of the day before it,
    /// if that is one the app pinned (`DailyNoteSettings.pinnedDay`), is unpinned: wherever that note is now, a moved folder included.
    /// Nothing changes if `day` is already the one pinned, so a note the person unpinned stays unpinned.
    mutating func pinDay(_ day: String, note path: String) {
        guard dailyNote.pinnedDay != day else { return }
        if let last = dailyNote.pinnedDay { pins.removeAll { FolderPath.name(of: $0) == last + ".md" } }
        pins.removeAll { $0 == path }
        pins.insert(path, at: 0)
        dailyNote.pinnedDay = day
    }

    mutating func removed(_ id: String) {
        pins.removeAll { $0 == id }
        folds[id] = nil
    }
}

nonisolated enum VaultStateFile {
    static func url(in root: URL) -> URL { root.appendingPathComponent(".noahos/state.json") }

    /// What the file holds, or defaults if there is none. A file that is there but is not valid JSON is set aside as
    /// `state.unreadable-<time>.json` rather than being overwritten later, and `recovered` says so (unless `setsAsideUnreadable` is
    /// false, for a reader that must not change the vault: it is then just not used). A file that cannot
    /// be read at all (no permission, not downloaded) throws, so the caller does not replace it with defaults.
    static func load(from root: URL, setsAsideUnreadable: Bool = true) throws -> (state: VaultState, recovered: Bool) {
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
        guard setsAsideUnreadable else { return (VaultState(), true) }
        let aside = file.deletingLastPathComponent().appendingPathComponent("state.unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        return (VaultState(), true)
    }

    /// The file's contents as they are on disk now, with nothing else of the caller's: for a reader that keeps its own copy and must
    /// notice another device's or app's change to it. Nil if there is no file, or it cannot be read as settings.
    static func onDisk(in root: URL) -> VaultState? {
        guard FileManager.default.fileExists(atPath: url(in: root).path), let loaded = try? load(from: root, setsAsideUnreadable: false),
              !loaded.recovered else { return nil }
        return loaded.state
    }

    /// Changes the settings in the file as they are on disk now, not as a device last read them, so that it changes only what it means to
    /// (the other device's changes since are kept). Throws, and writes nothing, if the file cannot be read as it is: it is never
    /// replaced by defaults. Returns the settings as they are written.
    @discardableResult
    static func update(in root: URL, _ change: (inout VaultState) -> Void) throws -> VaultState {
        let (current, recovered) = try load(from: root, setsAsideUnreadable: false)
        guard !recovered else { throw CocoaError(.fileReadCorruptFile) }
        var changed = current
        change(&changed)
        if changed != current { try save(changed, to: root) }
        return changed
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

/// Writes the state file off the main thread, in order, and only the newest state when several changes come at once.
/// File coordination can wait on other processes (iCloud, Finder), which must never stall the interface. `flush` waits
/// for what is queued, for when the app quits.
nonisolated final class VaultStateWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "VaultStateWriter", qos: .utility)
    private let lock = NSLock()
    private var pending: (state: VaultState, root: URL)?
    private var unfinished = 0

    /// Whether every save asked for has been written (or has failed). A file read while one is not could be older than the app's settings.
    var isIdle: Bool { lock.withLock { unfinished == 0 } }

    func save(_ state: VaultState, to root: URL, onFailure: @escaping @Sendable (Error) -> Void) {
        lock.withLock { pending = (state, root); unfinished += 1 }
        queue.async { [self] in
            defer { lock.withLock { unfinished -= 1 } }
            guard let job = lock.withLock({ defer { pending = nil }; return pending }) else { return }   // a newer save already took it
            do { try VaultStateFile.save(job.state, to: job.root) } catch { onFailure(error) }
        }
    }

    func flush() { queue.sync {} }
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

    /// The year folders that are done with, as the daily notes' folder would hold them: the folders next to today's (`2026`) named for
    /// an earlier year (`2025`). None when the folder setting is not made of a year (`{yyyy}` as its last part). `folders` are the
    /// vault's folders as paths.
    static func pastYearFolders(among folders: [String], settings: DailyNoteSettings, on date: Date, calendar: Calendar = .current) -> [String] {
        guard FolderPath.name(of: settings.folder) == "{yyyy}", let year = Int(name(for: date, calendar: calendar).prefix(4)) else { return [] }
        let level = FolderPath.parent(of: FolderPath.parent(of: path(for: date, settings: settings, calendar: calendar)))   // the folder `2026` is in
        return folders.filter { folder in
            let name = FolderPath.name(of: folder)
            return FolderPath.parent(of: folder) == level && name.count == 4 && Int(name).map { $0 < year } == true
        }.sorted()
    }
}
