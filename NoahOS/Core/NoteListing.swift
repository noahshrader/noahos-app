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

nonisolated struct NoteGroup: Identifiable, Sendable {
    var id: String { title }
    let title: String      // "" for a list with no sections
    var notes: [NoteRecord]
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

    /// The folder the place is, or "" (the vault's top) for All Notes and tags: where a note made there goes.
    var folderPath: String { if case .folder(let path) = self { path } else { "" } }

    /// The folder whose sort order is in effect: the open folder's own, or the shared default ("") for All Notes and tags.
    var sortKey: String { if case .folder(let path) = self { path } else { "" } }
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

    /// The list a place shows (All Notes when there is none): its notes in the sort the vault's settings give it, the pinned ones first (and
    /// in that sort too: a pin moves a note to the top, not out of the order). Not the notes that are the planner's first rows (`PlannerItem`).
    static func groups(in index: VaultIndex, place: SidebarItem?, state: VaultState) -> [NoteGroup] {
        let item = place ?? .allNotes
        let planners = Set(state.plannerItems(in: item, of: index).compactMap { $0.note?.id })      // the planner's list has these in a section of their own
        return groups(index.notes(in: item).filter { !planners.contains($0.id) }, sort: state.sort(for: item), pinned: state.pins)
    }

    /// With no pinned notes, Apple Notes style date sections, the newest or the oldest first (or one plain section when sorted by title).
    /// With some, a "Pinned" section, then a "Notes" section that everything else falls under, both in the order of the sort, so that the two are told apart.
    /// A pin whose note is not among `notes` (another folder, or gone) is simply not shown.
    static func groups(_ notes: [NoteRecord], sort: NoteSort, pinned: [String], now: Date = Date()) -> [NoteGroup] {
        let pins = Set(pinned)
        let pinnedNotes = sorted(notes.filter { pins.contains($0.id) }, by: sort)
        let rest = notes.filter { !pins.contains($0.id) }
        if !pinnedNotes.isEmpty {
            return [NoteGroup(title: pinnedTitle, notes: pinnedNotes), NoteGroup(title: notesTitle, notes: sorted(rest, by: sort))].filter { !$0.notes.isEmpty }
        }
        var groups: [NoteGroup] = []
        if sort.isByTitle { return rest.isEmpty ? [] : [NoteGroup(title: "", notes: sorted(rest, by: sort))] }
        // in date order, so a section's notes are together: a section title cannot repeat
        for note in sorted(rest, by: sort) {
            let title = DateBuckets.title(for: sort.date(of: note), now: now)
            if groups.last?.title == title { groups[groups.count - 1].notes.append(note) }
            else { groups.append(NoteGroup(title: title, notes: [note])) }
        }
        return groups
    }

    /// By title in natural order, or by the sort's date.
    private static func sorted(_ notes: [NoteRecord], by sort: NoteSort) -> [NoteRecord] {
        let ascending = sort.direction == .ascending
        if sort.isByTitle { return notes.sorted { ascending ? naturalOrder($0.title, $1.title) : naturalOrder($1.title, $0.title) } }
        return notes.sorted { ascending ? sort.date(of: $0) < sort.date(of: $1) : sort.date(of: $0) > sort.date(of: $1) }
    }
}
