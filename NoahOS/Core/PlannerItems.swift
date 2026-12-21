import Foundation

/// The first section of the planner folder's list, under the current year: the day's note, Progress (a view, not a note: the goals' results) and the
/// Scratchpad. The notes among them are not among the list's notes (`NoteListing.groups`).
nonisolated enum PlannerItemKind: Sendable {
    case dailyNote, progress, scratchpad

    /// The icon before the row's title.
    var symbol: String {
        switch self {
        case .dailyNote: "note.text"
        case .progress: "target"
        case .scratchpad: "pencil.and.scribble"
        }
    }

    /// The row's title: what the note is (the Scratchpad by its name, however the note is spelt).
    var title: String {
        switch self {
        case .dailyNote: "Daily Note"
        case .progress: Planner.progressTitle()
        case .scratchpad: Planner.scratchpadName
        }
    }

    /// What the row says under its title, where it has more: the day, for the day's note (its title, `2026-12-20`).
    func detail(of note: NoteRecord?) -> String? { self == .dailyNote ? note?.title : nil }
}

nonisolated struct PlannerItem: Identifiable, Equatable, Sendable {
    let kind: PlannerItemKind
    /// The note the row opens; none for Progress, which opens a view.
    let note: NoteRecord?
    /// What the list selects the row by: its note's path, or `Planner.progressID`.
    var id: String { note?.id ?? Planner.progressID }
}

nonisolated enum Planner {
    /// The planner's icon, wherever it is shown (the sidebar's row, the phone's tab): a closed book with lines on its cover, a notebook.
    static let symbol = "text.book.closed"

    /// The note the planner always keeps in its folder: made if it is not there, and used as it is where it is.
    static let scratchpadName = "Scratchpad"

    /// What a list selects the Progress row by (not a path, so no note has it).
    static let progressID = "planner-progress"

    /// What the Progress row is called, and the title of the view it opens: the year, then Progress (`2026 Progress`).
    static func progressTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { "\(sectionTitle(on: date, calendar: calendar)) Progress" }

    /// The heading of the planner folder's first section: the year it is.
    static func sectionTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { String(calendar.component(.year, from: date)) }
}

nonisolated extension VaultState {
    /// The planner's Scratchpad: the note of that name (in any case) directly in the planner folder; nil while dailies are not kept, and until it is made.
    func scratchpad(in index: VaultIndex) -> NoteRecord? {
        guard let planner = plannerFolder else { return nil }
        return index.noteIDsByPathKey[PathKey.normalize(FolderPath.join(planner, Planner.scratchpadName))].flatMap { index.notesByID[$0] }
    }

    /// The rows of the first section of the list of `place`: those of the planner folder (the day's note, where there is one, then Progress, then the
    /// Scratchpad, where there is one), and none anywhere else.
    func plannerItems(in place: SidebarItem?, of index: VaultIndex) -> [PlannerItem] {
        guard isPlanner(place) else { return [] }
        let day = dailyNoteListed(in: place, of: index).map { PlannerItem(kind: .dailyNote, note: $0) }
        let scratchpad = scratchpad(in: index).map { PlannerItem(kind: .scratchpad, note: $0) }
        return [day, PlannerItem(kind: .progress, note: nil), scratchpad].compactMap { $0 }
    }
}
