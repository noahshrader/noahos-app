import Foundation

nonisolated enum NoteSort: String, Codable, CaseIterable, Identifiable, Sendable {
    case modified, created, title
    var id: String { rawValue }
    var label: String { switch self { case .modified: "Date Modified"; case .created: "Date Created"; case .title: "Title" } }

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

    /// Pinned notes first, then Apple Notes style date sections (or one plain section when sorted by title).
    /// A pin whose note is not among `notes` (another folder, or gone) is simply not shown.
    static func groups(_ notes: [NoteRecord], sort: NoteSort, pinned: [String], now: Date = Date()) -> [NoteGroup] {
        let pins = Set(pinned)
        let order = Dictionary(pinned.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let pinnedNotes = notes.filter { pins.contains($0.id) }.sorted { order[$0.id]! < order[$1.id]! }
        let rest = notes.filter { !pins.contains($0.id) }
        var groups: [NoteGroup] = pinnedNotes.isEmpty ? [] : [NoteGroup(title: pinnedTitle, notes: pinnedNotes)]
        if sort == .title {
            groups.append(NoteGroup(title: "", notes: rest.sorted { naturalOrder($0.title, $1.title) }))
            return groups.filter { !$0.notes.isEmpty }
        }
        // newest first, so a section title can only repeat if sorting and bucketing disagree (they do not)
        for note in rest.sorted(by: { sort.date(of: $0) > sort.date(of: $1) }) {
            let title = DateBuckets.title(for: sort.date(of: note), now: now)
            if groups.last?.title == title { groups[groups.count - 1].notes.append(note) }
            else { groups.append(NoteGroup(title: title, notes: [note])) }
        }
        return groups
    }
}
