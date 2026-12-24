import Foundation

/// What a list is ordered by.
nonisolated enum NoteSortField: CaseIterable, Identifiable, Sendable {
    case modified, created, title
    var id: Self { self }

    var label: String {
        switch self {
        case .modified: "Date Modified"
        case .created: "Date Created"
        case .title: "Title"
        }
    }

    /// The way it runs when it is chosen: the newest dates first, titles from A.
    var usualDirection: NoteSortDirection { self == .title ? .ascending : .descending }
}

/// Which way a list runs: from the oldest date or from A, or from the newest date or from Z.
nonisolated enum NoteSortDirection: CaseIterable, Identifiable, Sendable {
    case ascending, descending
    var id: Self { self }
    var label: String { self == .ascending ? "Ascending" : "Descending" }
}

/// How a list is ordered: by what, and which way. What is saved is the case's name, which is why the first four are as they were
/// when only titles ran both ways (`modified` and `created` are newest first, `title` is from A).
nonisolated enum NoteSort: String, Codable, Sendable {
    case modified, created, title, titleDescending
    case modifiedAscending, createdAscending

    init(_ field: NoteSortField, _ direction: NoteSortDirection) {
        switch (field, direction) {
        case (.modified, .descending): self = .modified
        case (.modified, .ascending): self = .modifiedAscending
        case (.created, .descending): self = .created
        case (.created, .ascending): self = .createdAscending
        case (.title, .ascending): self = .title
        case (.title, .descending): self = .titleDescending
        }
    }

    var field: NoteSortField {
        switch self {
        case .modified, .modifiedAscending: .modified
        case .created, .createdAscending: .created
        case .title, .titleDescending: .title
        }
    }

    var direction: NoteSortDirection {
        switch self {
        case .modifiedAscending, .createdAscending, .title: .ascending
        case .modified, .created, .titleDescending: .descending
        }
    }

    var isByTitle: Bool { field == .title }

    /// Ordered by `field` instead: the same way if it already was, else the way that field usually runs.
    func ordered(by field: NoteSortField) -> NoteSort { self.field == field ? self : NoteSort(field, field.usualDirection) }

    func running(_ direction: NoteSortDirection) -> NoteSort { NoteSort(field, direction) }

    /// The date a row shows and a section groups by.
    func date(of note: NoteRecord) -> Date { field == .created ? note.created : note.modified }
}

nonisolated struct NoteGroup: Identifiable, Equatable, Sendable {
    var id: String { title }
    let title: String      // "" for a list with no sections
    var notes: [NoteRecord]
    /// Where the Progress row stands in the group, before the note at this place (`notes.count` for after the last): the planner's section only.
    var progressAt: Int?
    /// The icon before a note's title, by note id: the planner's section's notes (`PlannerSection`), and no others.
    var symbols: [String: String] = [:]

    /// Whether the group is the planner's year section (the only one with the Progress row and icons before its notes): the day's note and the development plan,
    /// which are where they are by what they are, so a pin neither puts them there nor takes them out, and they are not pinned or unpinned in the list.
    var isPlannerSection: Bool { progressAt != nil }

    /// Whether the group is the "Pinned" section, which a list has only when some of its notes are pinned.
    var isPinnedSection: Bool { title == NoteListing.pinnedTitle }

    /// A row of the group: a note, with its icon where it has one, or the Progress row (a view, not a note) among them.
    enum Entry: Identifiable, Equatable, Sendable {
        case note(NoteRecord, symbol: String?), progress

        /// What a list selects the row by: its note's path, or `Planner.progressID`.
        var id: String { if case .note(let note, _) = self { note.id } else { Planner.progressID } }
    }

    /// The group's rows, in order.
    var entries: [Entry] {
        var entries = notes.map { Entry.note($0, symbol: symbols[$0.id]) }
        if let progressAt { entries.insert(.progress, at: min(progressAt, entries.count)) }
        return entries
    }
}

/// What the note list shows: every note, one folder's own notes, or the notes with a tag.
nonisolated enum SidebarItem: Hashable, Sendable, Codable {
    case allNotes
    case folder(String)
    case tag(String)

    /// Whether the place is in the vault as `index` has it: a folder or tag that exists (or the inbox, which is offered before it has a
    /// note), or All Notes, which a vault with folders does not offer (it shows only when there are none).
    func isAvailable(in index: VaultIndex, inbox: InboxSettings) -> Bool {
        switch self {
        case .allNotes: index.folders.isEmpty
        case .folder(let path): index.folders.paths.contains(path) || self == inbox.place
        case .tag(let name): index.tags.contains { $0.name == name }
        }
    }

    /// The place that lists a note: its folder, or All Notes for a note at the vault's top.
    init(containing note: NoteRecord) { self = note.folder.isEmpty ? .allNotes : .folder(note.folder) }

    /// The folder the place is, or "" (the vault's top) for All Notes and tags: where a note made there goes, and whose sort order is in effect
    /// (the open folder's own, or the shared default for All Notes and tags).
    var folderPath: String { if case .folder(let path) = self { path } else { "" } }

    /// What the list is called: the folder's name, the tag with its `#`, or All Notes.
    var title: String {
        switch self {
        case .allNotes: "All Notes"
        case .folder(let path): FolderPath.name(of: path)
        case .tag(let name): "#" + name
        }
    }

    /// The symbol that goes with `title`.
    var symbol: String {
        switch self {
        case .allNotes: "tray.full"
        case .folder: "folder"
        case .tag: "number"
        }
    }
}

nonisolated extension VaultIndex {
    /// The notes of a place: a folder's own, not its subfolders'.
    func notes(in item: SidebarItem) -> [NoteRecord] {
        switch item {
        case .allNotes: notes
        case .folder(let path): notes.filter { $0.folder == path }
        case .tag(let tag): notes.filter { $0.tags.contains(tag) }
        }
    }
}

nonisolated enum NoteListing {
    static let pinnedTitle = "Pinned"
    static let notesTitle = "Notes"

    /// The note to show once `id` has left the list `groups`: the one after it, else the one before it (as Apple Notes does), or nil if it was the
    /// only one or is not in it.
    static func neighbour(of id: String, in groups: [NoteGroup]) -> String? {
        let ids = groups.flatMap(\.notes).map(\.id)
        guard let at = ids.firstIndex(of: id) else { return nil }
        return at + 1 < ids.count ? ids[at + 1] : (at > 0 ? ids[at - 1] : nil)
    }

    /// Everything a place's list is made of, and nothing else: the list is made from this alone, so two equal `Inputs` make the same list, and a change
    /// to anything that is not here (a folder opened in the sidebar, a heading folded, the Granola settings) does not make it again (`NoteListCache`).
    struct Inputs: Equatable, Sendable {
        let place: SidebarItem
        /// The planner folder's first section, which holds the development plan and the day's note: they are not among `notes`.
        let planner: PlannerSection?
        /// The place's other notes.
        let notes: [NoteRecord]
        let sort: NoteSort
        let pinned: Set<String>
        /// The day the list was made on: its date sections are relative to it.
        let day: Date

        init(index: VaultIndex, place: SidebarItem?, state: VaultState, now: Date = Date()) {
            let item = place ?? .allNotes
            self.place = item
            planner = state.plannerSection(in: item, of: index, on: now)
            let apart = Set(planner?.notes.map(\.id) ?? [])
            notes = apart.isEmpty ? index.notes(in: item) : index.notes(in: item).filter { !apart.contains($0.id) }
            sort = state.sort(for: item)
            pinned = Set(state.pins)      // which are pinned, not the order they were pinned in
            day = Calendar.current.startOfDay(for: now)
        }
    }

    /// The list a place shows (All Notes when there is none): its notes in the sort the vault's settings give it, the pinned ones first (and
    /// in that sort too: a pin moves a note to the top, not out of the order).
    static func groups(in index: VaultIndex, place: SidebarItem?, state: VaultState) -> [NoteGroup] {
        groups(Inputs(index: index, place: place, state: state), titles: TitleOrder())
    }

    static func groups(_ inputs: Inputs, titles: TitleOrder) -> [NoteGroup] {
        (inputs.planner.map { [$0.group] } ?? []) + groups(inputs.notes, sort: inputs.sort, pins: inputs.pinned, now: inputs.day, titles: titles)
    }

    /// With no pinned notes, Apple Notes style date sections, the newest or the oldest first (or one plain section when sorted by title).
    /// With some, a "Pinned" section, then a "Notes" section that everything else falls under, both in the order of the sort, so that the two are told apart.
    /// A pin whose note is not among `notes` (another folder, or gone) is simply not shown.
    static func groups(_ notes: [NoteRecord], sort: NoteSort, pinned: [String], now: Date = Date(), titles: TitleOrder = TitleOrder()) -> [NoteGroup] {
        groups(notes, sort: sort, pins: Set(pinned), now: now, titles: titles)
    }

    private static func groups(_ notes: [NoteRecord], sort: NoteSort, pins: Set<String>, now: Date, titles: TitleOrder) -> [NoteGroup] {
        let order = Order(notes, sort: sort, titles: titles)
        var pinnedAt: [Int] = [], restAt: [Int] = []      // one look at each note's id: hashing thousands of them is most of what a pin costs
        for at in notes.indices { if !pins.isEmpty && pins.contains(notes[at].id) { pinnedAt.append(at) } else { restAt.append(at) } }
        let pinnedNotes = order.sorted(pinnedAt), rest = order.sorted(restAt)
        if !pinnedNotes.isEmpty {
            return [NoteGroup(title: pinnedTitle, notes: pinnedNotes), NoteGroup(title: notesTitle, notes: rest)].filter { !$0.notes.isEmpty }
        }
        if sort.isByTitle { return rest.isEmpty ? [] : [NoteGroup(title: "", notes: rest)] }
        // in date order, so a section's notes are together: a section title cannot repeat
        var buckets = DateBuckets(now: now), groups: [NoteGroup] = []
        for note in rest {
            let title = buckets.title(for: sort.date(of: note))
            if groups.last?.title == title { groups[groups.count - 1].notes.append(note) }
            else { groups.append(NoteGroup(title: title, notes: [note])) }
        }
        return groups
    }

    /// How a list's notes run: by title in natural order, or by the sort's date. Ties keep the order the notes came in, either way round.
    private struct Order {
        let notes: [NoteRecord], sort: NoteSort
        /// For a sort by title: each note's place in natural order (`TitleOrder`), so a pin or a sort that runs the other way compares numbers.
        let ranks: [Int]

        init(_ notes: [NoteRecord], sort: NoteSort, titles: TitleOrder) {
            self.notes = notes; self.sort = sort
            ranks = sort.isByTitle ? titles.ranks(of: notes.map(\.title)) : []
        }

        func sorted(_ indices: [Int]) -> [NoteRecord] {
            let ascending = sort.direction == .ascending
            if sort.isByTitle {
                return indices.sorted { a, b in ranks[a] == ranks[b] ? a < b : (ascending ? ranks[a] < ranks[b] : ranks[a] > ranks[b]) }.map { notes[$0] }
            }
            func date(_ at: Int) -> Date { sort.date(of: notes[at]) }
            return indices.sorted { a, b in
                let (x, y) = (date(a), date(b))
                return x == y ? a < b : (ascending ? x < y : x > y)
            }.map { notes[$0] }
        }
    }
}

/// The places' lists as they were last made, so that a list is made again only when its `Inputs` have changed (the sort of a vault of thousands of
/// notes is the one thing a person feels in switching folders, and most changes to the settings or the index leave a list as it was).
/// Used from one actor, as the shells do.
nonisolated final class NoteListCache {
    private var made: [SidebarItem: (inputs: NoteListing.Inputs, groups: [NoteGroup])] = [:]
    private let titles = TitleOrder()
    /// How many lists have been made (not found already made): a scenario and the tests ask.
    private(set) var madeCount = 0
    /// More places than a person has open at once: past it the lists are dropped, not kept without end.
    private static let capacity = 16

    func groups(in index: VaultIndex, place: SidebarItem?, state: VaultState, now: Date = Date()) -> [NoteGroup] {
        let inputs = NoteListing.Inputs(index: index, place: place, state: state, now: now)
        if let kept = made[inputs.place], kept.inputs == inputs { return kept.groups }
        let groups = NoteListing.groups(inputs, titles: titles)
        madeCount += 1
        if made.count >= Self.capacity { made.removeAll() }
        made[inputs.place] = (inputs, groups)
        return groups
    }

    /// Another vault is open: its lists are not these.
    func reset() { made = [:] }
}

/// The order of titles in `naturalOrder`, kept from one list to the next: sorting thousands of titles in it is a few thousand comparisons each of
/// which asks the system's collation, and a list made again for a pin, a note saved or a sort run the other way has the same titles as the one before.
nonisolated final class TitleOrder {
    private var titles: [String] = [], ranks: [Int] = []

    /// Each title's rank in `naturalOrder` (titles that neither is before share one), for the titles as given.
    func ranks(of given: [String]) -> [Int] {
        if given == titles { return ranks }
        let bridged = given.map { $0 as NSString }      // compared as the system's own strings: the same comparison, without converting each time
        let order = given.indices.sorted { bridged[$0].localizedStandardCompare(given[$1]) == .orderedAscending }
        var result = [Int](repeating: 0, count: given.count), rank = 0
        for (place, at) in order.enumerated() where place > 0 {
            if bridged[order[place - 1]].localizedStandardCompare(given[at]) != .orderedSame { rank += 1 }
            result[at] = rank
        }
        titles = given; ranks = result
        return result
    }
}
