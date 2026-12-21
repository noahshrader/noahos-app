import Foundation

/// The first section of the planner folder's list, under the current year: the day's note, Progress (a view, not a note: the goals' results), and the
/// development plan. The notes among them are not among the list's notes (`NoteListing.groups`).
nonisolated enum PlannerItemKind: Sendable {
    case dailyNote, progress, developmentPlan

    /// The icon before the row's title.
    var symbol: String {
        switch self {
        case .dailyNote: "note.text"
        case .progress: "target"
        case .developmentPlan: "star"
        }
    }

    /// The row's title: what the note is (the plan by its name, however the note is spelt).
    var title: String {
        switch self {
        case .dailyNote: "Daily Note"
        case .progress: Planner.progressTitle()
        case .developmentPlan: Planner.developmentPlanName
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

    /// The development plan: the note Progress reads its areas from (`GoalsPlan`), which the planner always keeps in its folder: made, empty, if there is none,
    /// and used as it is where it is. The name of one that is made; one that is there is called what it is called.
    static let developmentPlanName = "Development Plan"

    /// What a list selects the Progress row by (not a path, so no note has it).
    static let progressID = "planner-progress"

    /// What the Progress row is called, and the title of the view it opens: the year, then Progress (`2026 Progress`).
    static func progressTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { "\(sectionTitle(on: date, calendar: calendar)) Progress" }

    /// The heading of the planner folder's first section: the year it is.
    static func sectionTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { String(calendar.component(.year, from: date)) }
}

nonisolated extension VaultState {
    /// The development plan of `year`: the planner folder's note that `GoalsPlan` takes for it (a pinned one before any other, then the year's). What Progress
    /// reads its areas from, and what the planner's row opens, so that they are the same note.
    func planNote(in index: VaultIndex, year: Int) -> NoteRecord? {
        let folder = DailyNote.plannerFolder(goals.plannerFolder)
        return GoalsPlan.note(among: index.notes.filter { $0.folder == folder }, year: year, pinned: Set(pins))
    }

    /// The planner's development plan: `planNote` for this year; nil while dailies are not kept, and until there is one.
    func developmentPlan(in index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        plannerFolder == nil ? nil : planNote(in: index, year: calendar.component(.year, from: date))
    }

    /// The rows of the first section of the list of `place`: those of the planner folder (the day's note, where there is one, then Progress, then the
    /// development plan, where there is one), and none anywhere else.
    func plannerItems(in place: SidebarItem?, of index: VaultIndex) -> [PlannerItem] {
        guard isPlanner(place) else { return [] }
        let day = dailyNoteListed(in: place, of: index).map { PlannerItem(kind: .dailyNote, note: $0) }
        let plan = developmentPlan(in: index).map { PlannerItem(kind: .developmentPlan, note: $0) }
        return [day, PlannerItem(kind: .progress, note: nil), plan].compactMap { $0 }
    }
}
