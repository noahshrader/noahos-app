import Foundation

/// What daily notes start from, and whether they are kept (`DailiesModel`). They go in the year's folder in the planner folder
/// (`DailyNote.yearFolder`), so there is no folder to choose here.
nonisolated struct DailyNoteSettings: Codable, Equatable, Sendable {
    /// Workspace-relative path of the Markdown file a new daily note is copied from. A missing template means a blank note.
    var template: String? = "Resources/Templates/Day Template.md"
    /// Whether a day's note is made by itself (`DailiesModel`; it is not pinned), and the planner folder, with the years in it, is shown
    /// above the folders (`WorkspaceState.plannerFolder`). (⌘D makes today's note whether or not this is on.)
    var enabled = false

    init(template: String? = "Resources/Templates/Day Template.md", enabled: Bool = false) {
        self.template = template; self.enabled = enabled
    }

    /// (A file of an older version has a `pinnedDay` too, which is not read: the app no longer pins a day's note.)
    private enum CodingKeys: String, CodingKey { case template, enabled }

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.template) { template = try c.decodeIfPresent(String.self, forKey: .template) }   // `null` is no template, a missing key the default
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
    }

    /// No template is written as `null`, so that it is not read back as the default one.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(template, forKey: .template)
        try c.encode(enabled, forKey: .enabled)
    }
}

/// The app's own settings for one workspace: things the files do not carry. Stored beside the notes, in
/// `.noahos/state.json`, so they travel with the workspace. Everything is keyed by workspace-relative path.
nonisolated struct WorkspaceState: Codable, Equatable, Sendable {
    var version = 1
    var pins: [String] = []
    /// Sort order per folder path. The empty path holds the default (`defaultSort`): the order of every folder without one of its own, and of
    /// All Notes and the tags, which have no folder to give it.
    var sortByFolder: [String: NoteSort] = [:]
    /// The order folders were dragged into in the sidebar: for each parent folder path (the empty path is the top level),
    /// its subfolders' names in order. A folder that is not listed follows the listed ones, in natural order.
    var folderOrder: [String: [String]] = [:]
    /// The headings folded in each note, by note path, as `FoldableHeading.key`s: what was folded stays folded the next time
    /// the note is opened, here or on another device the workspace syncs to.
    var folds: [String: [String]] = [:]
    /// The folders opened in the sidebar of the Mac, by path: they stay open the next time, and on another Mac the workspace syncs to. The iPhone keeps its own,
    /// on the device (`PhoneWorkspace.savedSidebarExpansion`; `AUDIT-PLAN.md` I2).
    var expandedFolders: [String] = []
    /// The goals check's suggested tasks the person has added to a day or dismissed (`TaskSuggestion.id`), on every device: one the check suggests again stays gone.
    var usedSuggestions: [String] = []
    var dailyNote = DailyNoteSettings()
    var timeline = TimelineSettings()
    var granola = GranolaSettings()
    var goals = GoalsSettings()
    var feed = FeedSettings()
    var inbox = InboxSettings()
    var mcp = MCPSettings()
    var career = CareerSettings()
    /// How the app is dressed (`Theme`), on every device.
    var theme = Theme.standard
    /// The Noah Shrader theme's accent colour (the default theme keeps the system's blue, whatever this is).
    var accent = AccentChoice.standard
    /// Whether a note's links are drawn as chips (`LinkChipLook`), on every device.
    var linkChips = false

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
        usedSuggestions = try c.decodeIfPresent([String].self, forKey: .usedSuggestions) ?? usedSuggestions
        dailyNote = try c.decodeIfPresent(DailyNoteSettings.self, forKey: .dailyNote) ?? dailyNote
        timeline = (try? c.decodeIfPresent(TimelineSettings.self, forKey: .timeline)) ?? timeline
        granola = (try? c.decodeIfPresent(GranolaSettings.self, forKey: .granola)) ?? granola
        goals = (try? c.decodeIfPresent(GoalsSettings.self, forKey: .goals)) ?? goals
        feed = (try? c.decodeIfPresent(FeedSettings.self, forKey: .feed)) ?? feed
        inbox = (try? c.decodeIfPresent(InboxSettings.self, forKey: .inbox)) ?? inbox
        mcp = (try? c.decodeIfPresent(MCPSettings.self, forKey: .mcp)) ?? mcp
        career = (try? c.decodeIfPresent(CareerSettings.self, forKey: .career)) ?? career
        linkChips = (try? c.decodeIfPresent(Bool.self, forKey: .linkChips)) ?? linkChips
        theme = (try? c.decodeIfPresent(Theme.self, forKey: .theme)) ?? theme      // a theme this version does not know is the default
        accent = (try? c.decodeIfPresent(AccentChoice.self, forKey: .accent)) ?? accent
    }

    func isExpanded(_ folder: String) -> Bool { expandedFolders.contains(folder) }

    /// The planner folder, which the sidebar shows above the folders in place of where it is, with the years in it (each year's daily notes are in a folder of
    /// its own), while dailies are kept; nil while they are not, and where the planner folder is the top of the workspace.
    var plannerFolder: String? {
        guard dailyNote.enabled else { return nil }
        let folder = DailyNote.plannerFolder(goals.plannerFolder)
        return folder.isEmpty ? nil : folder
    }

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
    func sort(for place: SidebarItem?) -> NoteSort { sort(forFolder: (place?.folderPath ?? "")) }
    mutating func setSort(_ sort: NoteSort, for place: SidebarItem?) { setSort(sort, forFolder: (place?.folderPath ?? "")) }

    /// `folders` (the scan's natural order) with every level in the order the person dragged it into. A folder is ranked by its path, not the
    /// name it shows, so one shown under the name it is being renamed to keeps its place.
    ///
    /// A level whose saved order is its names in order, A to Z or Z to A (`sortFolders`), stays in that order as folders come: a new year's folder goes where the sort puts it, not after them all.
    /// Any other saved order is the person's own, and a folder not in it comes last.
    func ordered(_ folders: [FolderNode], parent: String = "") -> [FolderNode] {
        let saved = folderOrder[parent] ?? []
        let rank = Dictionary(saved.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let byName = Self.nameOrder(of: saved)
        func name(_ folder: FolderNode) -> String { FolderPath.name(of: folder.id) }
        return folders.enumerated().sorted {   // listed folders by their saved position, the others after them as scanned
            if let ascending = byName, name($0.element) != name($1.element) { return ascending ? naturalOrder(name($0.element), name($1.element)) : naturalOrder(name($1.element), name($0.element)) }
            return (rank[name($0.element)] ?? saved.count, $0.offset) < (rank[name($1.element)] ?? saved.count, $1.offset)
        }.map { var node = $0.element; node.children = node.children.map { ordered($0, parent: node.id) }; return node }
    }

    /// Whether `names` (a level's saved order) is its names sorted, A to Z (true) or Z to A (false), and not the person's own order: three or more, so that a drag of two folders is not taken for a sort.
    private static func nameOrder(of names: [String]) -> Bool? {
        guard names.count >= 3 else { return nil }
        let ascending = names.sorted(by: naturalOrder)
        return names == ascending ? true : names == ascending.reversed() ? false : nil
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
    /// daily note's template follow it. In its old parent's saved order it is gone.
    mutating func movedFolder(from old: String, to new: String) {
        func follow(_ path: String) -> String { FolderPath.afterMoving(path, from: old, to: new) }
        pins = pins.map(follow)
        sortByFolder = Dictionary(sortByFolder.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        folderOrder = Dictionary(folderOrder.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        folds = Dictionary(folds.map { (follow($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        expandedFolders = expandedFolders.map(follow)
        folderOrder[FolderPath.parent(of: old)]?.removeAll { $0 == FolderPath.name(of: old) }
        dailyNote.template = dailyNote.template.map(follow)
        granola.meetingsFolder = follow(granola.meetingsFolder)
        goals.progressNote = follow(goals.progressNote)
        goals.plannerFolder = follow(goals.plannerFolder)
        feed.folder = follow(feed.folder)
        inbox.folder = follow(inbox.folder)
        mcp.movedFolder(from: old, to: new)
    }

    /// A folder renamed (`new` is `old`'s path with another last part): as when it is moved, and it keeps its place among its folders.
    mutating func renamedFolder(from old: String, to new: String) {
        let parent = FolderPath.parent(of: old)
        let slot = folderOrder[parent]?.firstIndex(of: FolderPath.name(of: old))
        movedFolder(from: old, to: new)
        if let slot, var order = folderOrder[parent] {
            order.insert(FolderPath.name(of: new), at: min(slot, order.count))
            folderOrder[parent] = order
        }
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

    /// A pin, a note's folds and the note Progress reads for the goals follow it when the note is renamed; the first two go when it is deleted.
    mutating func renamed(_ old: String, to new: String) {
        pins = pins.map { $0 == old ? new : $0 }
        folds[new] = folds.removeValue(forKey: old)
        if goals.progressNote == old { goals.progressNote = new }
    }

    mutating func removed(_ id: String) {
        pins.removeAll { $0 == id }
        folds[id] = nil
    }

    /// A folder deleted, with everything in it: the pins and folds of its notes, its sort and the order of its folders, and its place in its
    /// parent's order go. (What names it in another setting, the inbox's folder for one, is left: it names a folder that is not there.)
    mutating func removedFolder(_ folder: String) {
        func isGone(_ path: String) -> Bool { FolderPath.isWithin(path, folder: folder) }
        pins.removeAll(where: isGone)
        folds = folds.filter { !isGone($0.key) }
        sortByFolder = sortByFolder.filter { !isGone($0.key) }
        folderOrder = folderOrder.filter { !isGone($0.key) }
        folderOrder[FolderPath.parent(of: folder)]?.removeAll { $0 == FolderPath.name(of: folder) }
        expandedFolders.removeAll(where: isGone)
    }
}

nonisolated enum WorkspaceStateFile {
    static func url(in root: URL) -> URL { root.appendingPathComponent(".noahos/state.json") }

    /// What the file holds, or defaults if there is none. A file that is there but is not valid JSON is set aside as
    /// `state.unreadable-<time>.json` rather than being overwritten later, and `recovered` says so (unless `setsAsideUnreadable` is
    /// false, for a reader that must not change the workspace: it is then just not used). A file that cannot
    /// be read at all (no permission, not downloaded) throws, so the caller does not replace it with defaults.
    static func load(from root: URL, setsAsideUnreadable: Bool = true) throws -> (state: WorkspaceState, recovered: Bool) {
        let file = url(in: root)
        guard FileManager.default.fileExists(atPath: file.path) else { return (WorkspaceState(), false) }
        var coordError: NSError?
        var read: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: file, options: [], error: &coordError) { u in
            read = Result { try Data(contentsOf: u) }
        }
        if let coordError { throw coordError }
        let data = try read!.get()
        if let state = try? JSONDecoder().decode(WorkspaceState.self, from: data) { return (state, false) }
        guard setsAsideUnreadable else { return (WorkspaceState(), true) }
        let aside = file.deletingLastPathComponent().appendingPathComponent("state.unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        return (WorkspaceState(), true)
    }

    /// The file's contents as they are on disk now, with nothing else of the caller's: for a reader that keeps its own copy and must
    /// notice another device's or app's change to it. Nil if there is no file, or it cannot be read as settings.
    static func onDisk(in root: URL) -> WorkspaceState? {
        guard FileManager.default.fileExists(atPath: url(in: root).path), let loaded = try? load(from: root, setsAsideUnreadable: false),
              !loaded.recovered else { return nil }
        return loaded.state
    }

    /// Changes the settings in the file as they are on disk now, not as a device last read them, so that it changes only what it means to
    /// (the other device's changes since are kept). Throws, and writes nothing, if the file cannot be read as it is: it is never
    /// replaced by defaults. Returns the settings as they are written.
    @discardableResult
    static func update(in root: URL, _ change: (inout WorkspaceState) -> Void) throws -> WorkspaceState {
        try modify(in: root) { var settings = $0 ?? WorkspaceState(); change(&settings); return settings }
    }

    /// Writes the settings a device holds (`local`) on top of the file as it is now, keeping what another device wrote since `base`, the
    /// settings the device started from (`WorkspaceState.merged`). Throws, and writes nothing, if the file is there but cannot be read: it
    /// is never replaced. Returns what the file holds now.
    @discardableResult
    static func write(_ local: WorkspaceState, since base: WorkspaceState, in root: URL) throws -> WorkspaceState {
        try modify(in: root) { $0.map { WorkspaceState.merged(base: base, local: local, remote: $0) } ?? local }
    }

    /// Reads the file, works out what it should hold from that (`transform` is given nil if there is no file), and writes it if that is not
    /// what it holds, all in one coordinated write: another device's write is either before the read or after the write, never between, where
    /// it would be undone. The file is never replaced if it cannot be read.
    private static func modify(in root: URL, _ transform: (WorkspaceState?) -> WorkspaceState) throws -> WorkspaceState {
        let file = url(in: root)
        var coordError: NSError?
        var outcome: Result<WorkspaceState, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { u in
            outcome = Result {
                var current: WorkspaceState?
                if FileManager.default.fileExists(atPath: u.path) {
                    let data = try Data(contentsOf: u)
                    guard let decoded = try? JSONDecoder().decode(WorkspaceState.self, from: data) else { throw CocoaError(.fileReadCorruptFile) }
                    current = decoded
                }
                let next = transform(current)
                if next != (current ?? WorkspaceState()) {
                    try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try encoded(next).write(to: u, options: .atomic)
                }
                return next
            }
        }
        if let coordError { throw coordError }
        return try outcome!.get()
    }

    private static func encoded(_ state: WorkspaceState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(state)
    }

    /// Makes the file hold exactly `state`, whatever it held (but not one that cannot be read). For a device that is not working from
    /// what was in the file, and for setting one up.
    static func save(_ state: WorkspaceState, to root: URL) throws { try modify(in: root) { _ in state } }
}

/// Writes the state file off the main thread, in order, and only the newest state when several changes come at once. What it writes
/// goes on top of what another device wrote to the file meanwhile (`WorkspaceStateFile.write`), for which it keeps the settings its caller
/// started from: what it was given to write last, until the caller says it has taken up what the file holds (`startFrom`). File
/// coordination can wait on other processes (iCloud, Finder), which must never stall the interface. `flush` waits for what is queued,
/// for when the app quits.
nonisolated final class WorkspaceStateWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "WorkspaceStateWriter", qos: .utility)
    private let lock = NSLock()
    private var pending: (state: WorkspaceState, root: URL)?
    private var base = WorkspaceState()
    private var unfinished = 0

    /// Whether every save asked for has been written (or has failed). A file read while one is not could be older than the app's settings.
    var isIdle: Bool { lock.withLock { unfinished == 0 } }

    /// The settings as the caller holds them now, having read them from the file or taken up what a save left in it: its changes from here
    /// on are changes to these. Not while a save is waiting.
    func startFrom(_ state: WorkspaceState) { lock.withLock { base = state } }

    /// `onSaved` gets what the file holds once the save is in it: the settings, with whatever another device changed.
    func save(_ state: WorkspaceState, to root: URL, onSaved: @escaping @Sendable (WorkspaceState) -> Void = { _ in }, onFailure: @escaping @Sendable (Error) -> Void) {
        lock.withLock { pending = (state, root); unfinished += 1 }
        queue.async { [self] in
            guard let (job, base) = lock.withLock({ defer { pending = nil }; return pending.map { ($0, self.base) } }) else {   // a newer save already took it
                lock.withLock { unfinished -= 1 }
                return
            }
            let outcome = Result { try WorkspaceStateFile.write(job.state, since: base, in: job.root) }
            lock.withLock {
                if case .success = outcome { self.base = job.state }     // not what the file holds: the caller may not have taken that up
                unfinished -= 1
            }
            switch outcome {
            case .success(let written): onSaved(written)
            case .failure(let error): onFailure(error)
            }
        }
    }

    func flush() { queue.sync {} }
}

nonisolated enum DailyNote {
    /// What a new daily note starts with: the text of the template note at `path`, or nothing where there is none, it is missing or it leads out of the workspace.
    static func template(at path: String?, in root: URL) -> Data {
        path.flatMap { path in
            path.split(separator: "/").contains("..") ? nil : try? Data(contentsOf: root.appendingPathComponent(path))
        } ?? Data()
    }

    /// The calendar days' notes are named in: the Gregorian, in `calendar`'s time zone, whatever calendar the person uses. What a `CalendarDay` of a day's note is turned into a
    /// date, and counted on, in.
    static func calendar(_ calendar: Calendar = .current) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }

    /// The day `date` is in (`calendar(_:)`): what the day's note is named by.
    static func day(for date: Date, calendar: Calendar = .current) -> CalendarDay { CalendarDay(date, calendar: self.calendar(calendar)) }

    /// `2026-12-16`
    static func name(for date: Date, calendar: Calendar = .current) -> String { day(for: date, calendar: calendar).key }

    /// The day a daily note's title names: `2026-12-16`, or that followed by a space and more (`2026-12-16 🚢`), as a day's note the person has added to the name of.
    /// Nil for any other title.
    static func day(ofTitle title: String) -> CalendarDay? {
        guard title.count == 10 || title.dropFirst(10).first == " " else { return nil }
        return CalendarDay(key: String(title.prefix(10)))
    }

    /// The day the note `id` is the daily note of: one whose title names a day (`day(ofTitle:)`), in that day's year folder in the planner folder. Nil for any other note.
    static func day(ofNote id: String, planner: String) -> CalendarDay? {
        guard let day = day(ofTitle: NotePath.title(of: id)), FolderPath.parent(of: id) == yearFolder(for: day, planner: planner) else { return nil }
        return day
    }

    /// The day written out: `December 30, 2026`, in the person's language (`locale`).
    static func heading(of day: CalendarDay, locale: Locale = .current) -> String {
        let calendar = Self.calendar()
        return day.date(in: calendar).formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide).day().year())
    }

    /// The title a daily note is shown with at the top of the note: its day written out (`heading(of:)`), followed by what the person added to the name after the date, if anything
    /// (`2026-12-30 🚢` is `December 30, 2026 🚢`). Its file, and its place in the lists, are named by the date as it is (`2026-12-30`). Nil for a note that is not one day's.
    static func displayedTitle(ofNote id: String, planner: String, locale: Locale = .current) -> String? {
        guard let day = day(ofNote: id, planner: planner) else { return nil }
        return heading(of: day, locale: locale) + NotePath.title(of: id).dropFirst(day.key.count)
    }

    /// The file name for a title typed over the title of a day's note (`day`): the title as it is shown (`displayedTitle`), or the file's own (`2026-12-30`), with or without more after
    /// the date, is that day's name, with what follows kept. Nil for a title that does not begin with the day: the date is the note's name.
    static func fileTitle(forTyped typed: String, ofDay day: CalendarDay, locale: Locale = .current) -> String? {
        for lead in [heading(of: day, locale: locale), day.key] where typed.hasPrefix(lead) {
            let rest = typed.dropFirst(lead.count)
            if rest.isEmpty || rest.first == " " { return day.key + rest }
        }
        return nil
    }

    /// The days that have a note (`day(ofNote:)`): what the planner's days outline (`PlannerDays`).
    static func days(withNotesIn index: WorkspaceIndex, planner: String) -> Set<CalendarDay> {
        let folder = plannerFolder(planner)
        return Set(index.notes.lazy.filter { FolderPath.isWithin($0.folder, folder: folder) }.compactMap { day(ofNote: $0.id, planner: planner) })
    }

    /// The note of `day`: `Planner/2026/2026-12-16.md` where it is there, or else the first note in the year's folder whose title names the day (`day(ofTitle:)`), so that a
    /// day's note the person renamed is still the day's. The one opened for the day, and the reason none is made for it. Nil where the day has none.
    static func note(on day: CalendarDay, planner: String, in index: WorkspaceIndex) -> NoteRecord? {
        let folder = yearFolder(for: day, planner: planner)
        if let note = index.notesByID[NotePath.id(folder: folder, title: day.key)] { return note }
        return index.notes.filter { $0.folder == folder && Self.day(ofTitle: $0.title) == day }.min { $0.title < $1.title }
    }

    /// The planner folder the setting names, as a path in the workspace (`FolderPath.cleaned`).
    static func plannerFolder(_ setting: String) -> String { FolderPath.cleaned(setting) }

    /// The folder the year's daily notes are kept in, in the planner folder: `Planner/2026`.
    static func yearFolder(for day: CalendarDay, planner: String) -> String {
        FolderPath.join(plannerFolder(planner), String(day.key.prefix(4)))
    }

    static func yearFolder(for date: Date, planner: String, calendar: Calendar = .current) -> String {
        yearFolder(for: day(for: date, calendar: calendar), planner: planner)
    }

    /// Workspace-relative path of the daily note for `date`, e.g. `Planner/2026/2026-12-16.md`.
    static func path(for date: Date, planner: String, calendar: Calendar = .current) -> String {
        NotePath.id(folder: yearFolder(for: date, planner: planner, calendar: calendar), title: name(for: date, calendar: calendar))
    }

    /// The year folders at the top of the workspace (`2026`), where the years were kept before they went in the planner folder: they belong in it.
    /// None when the planner folder is the top of the workspace itself. `folders` are the workspace's folders as paths.
    static func strayYearFolders(among folders: [String], planner: String) -> [String] {
        guard !planner.isEmpty else { return [] }
        return folders.filter { $0.count == 4 && $0.allSatisfy { ("0"..."9").contains($0) } }.sorted()
    }
}
