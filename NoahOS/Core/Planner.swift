import Foundation

/// What the planner folder's list has that other lists have not: a first section, under the current year, with the development plan, the Progress row (a view,
/// not a note: the goals' results) and the day's note, the notes among them with an icon, and otherwise the notes of the list like any other.
nonisolated enum Planner {
    /// The planner's icon, wherever it is shown (the sidebar's row, the phone's tab): a closed book with lines on its cover, a notebook.
    static let symbol = "text.book.closed"

    /// The development plan: the note Progress reads its areas from (`GoalsPlan`), which the planner always keeps in its folder: made, empty, if there is none,
    /// and used as it is where it is. The name of one that is made; one that is there is called what it is called.
    static let developmentPlanName = "Development Plan"

    /// What a list selects the Progress row by (not a path, so no note has it).
    static let progressID = "planner-progress"

    /// The heading of the planner folder's first section: the year it is.
    static func yearTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { String(calendar.component(.year, from: date)) }

    /// What the Progress row is called, and the title of the view it opens: the year, then Progress (`2026 Progress`).
    static func progressTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { "\(yearTitle(on: date, calendar: calendar)) Progress" }

    /// The icons before the planner's own rows: Progress, the day's note and the development plan; and before the heading of This Week's Focus, which is a card of the phone's.
    static let progressSymbol = "target", dayNoteSymbol = "note.text", developmentPlanSymbol = "star", focusSymbol = "scope"
}

/// The planner folder's first section, under the year: the Progress row, then the day's note and the development plan, each note where there is one, with its icon.
nonisolated struct PlannerSection: Equatable, Sendable {
    let title: String
    let plan: NoteRecord?
    let day: NoteRecord?

    var notes: [NoteRecord] { [day, plan].compactMap { $0 } }

    var group: NoteGroup {
        var symbols: [String: String] = [:]
        if let plan { symbols[plan.id] = Planner.developmentPlanSymbol }
        if let day { symbols[day.id] = Planner.dayNoteSymbol }
        return NoteGroup(title: title, notes: notes, progressAt: 0, symbols: symbols)
    }
}

nonisolated extension VaultState {
    /// The development plan of `year`: the planner folder's note that `GoalsPlan` takes for it (a pinned one before any other, then the year's). What Progress
    /// reads its areas from, and what the planner's row opens, so that they are the same note.
    func planNote(in index: VaultIndex, year: Int) -> NoteRecord? {
        let folder = DailyNote.plannerFolder(goals.plannerFolder)
        return GoalsPlan.note(among: index.notes.filter { $0.folder == folder }, year: year, pinned: Set(pins))
    }

    /// The planner's development plan: `planNote` for this year; nil while dailies are not kept, and until there is one.
    func developmentPlan(in index: VaultIndex) -> NoteRecord? {
        plannerFolder == nil ? nil : planNote(in: index, year: Calendar.current.component(.year, from: Date()))
    }

    /// The first section of the list of `place`: the planner folder's has one, and no other list does.
    func plannerSection(in place: SidebarItem?, of index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> PlannerSection? {
        guard isPlanner(place) else { return nil }
        return PlannerSection(title: Planner.yearTitle(on: date, calendar: calendar), plan: developmentPlan(in: index),
                              day: dailyNoteListed(in: place, of: index, on: date, calendar: calendar))
    }

    /// Whether the list of `place` has the Progress row: the planner folder's does, and no other.
    func listsProgress(in place: SidebarItem?) -> Bool { isPlanner(place) }
}
