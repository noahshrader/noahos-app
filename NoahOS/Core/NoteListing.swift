import Foundation

nonisolated enum NoteSort: String, Codable, Identifiable, Sendable {
    case modified, created, title, titleDescending
    var id: String { rawValue }

    /// What the sort menu lists: by title is one choice, and which way it runs is chosen under it.
    static let kinds: [NoteSort] = [.modified, .created, .title]
    static let titleDirections: [NoteSort] = [.title, .titleDescending]

    var kind: NoteSort { self == .titleDescending ? .title : self }
    var isByTitle: Bool { kind == .title }

    var label: String {
        switch self {
        case .modified: "Date Modified"
        case .created: "Date Created"
        case .title: "Title"
        case .titleDescending: "Title (Z to A)"
        }
    }

    /// The choice that sets the direction of a sort by title.
    var directionLabel: String { self == .titleDescending ? "Name (Z to A)" : "Name (A to Z)" }

    /// The date a row shows and a section groups by.
    func date(of note: NoteRecord) -> Date { self == .created ? note.created : note.modified }
}

nonisolated struct NoteGroup: Identifiable, Sendable {
    var id: String { title }
    let title: String      // "" for a list with no sections
    var notes: [NoteRecord]
}

nonisolated enum NoteListing {
    static let pinnedTitle = "Pinned"
    static let notesTitle = "Notes"

    /// With no pinned notes, Apple Notes style date sections (or one plain section when sorted by title). With some, a "Pinned"
    /// section, then a "Notes" section that everything else falls under, in the order of the sort, so that the two are told apart.
    /// A pin whose note is not among `notes` (another folder, or gone) is simply not shown.
    static func groups(_ notes: [NoteRecord], sort: NoteSort, pinned: [String], now: Date = Date()) -> [NoteGroup] {
        let pins = Set(pinned)
        let order = Dictionary(pinned.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let pinnedNotes = notes.filter { pins.contains($0.id) }.sorted { order[$0.id]! < order[$1.id]! }
        let rest = notes.filter { !pins.contains($0.id) }
        if !pinnedNotes.isEmpty {
            return [NoteGroup(title: pinnedTitle, notes: pinnedNotes), NoteGroup(title: notesTitle, notes: sorted(rest, by: sort))].filter { !$0.notes.isEmpty }
        }
        var groups: [NoteGroup] = []
        if sort.isByTitle { return rest.isEmpty ? [] : [NoteGroup(title: "", notes: sorted(rest, by: sort))] }
        // newest first, so a section title can only repeat if sorting and bucketing disagree (they do not)
        for note in sorted(rest, by: sort) {
            let title = DateBuckets.title(for: sort.date(of: note), now: now)
            if groups.last?.title == title { groups[groups.count - 1].notes.append(note) }
            else { groups.append(NoteGroup(title: title, notes: [note])) }
        }
        return groups
    }

    /// By title in natural order, A to Z or Z to A, or newest first by the sort's date.
    private static func sorted(_ notes: [NoteRecord], by sort: NoteSort) -> [NoteRecord] {
        switch sort {
        case .title: notes.sorted { naturalOrder($0.title, $1.title) }
        case .titleDescending: notes.sorted { naturalOrder($1.title, $0.title) }
        case .modified, .created: notes.sorted { sort.date(of: $0) > sort.date(of: $1) }
        }
    }
}
