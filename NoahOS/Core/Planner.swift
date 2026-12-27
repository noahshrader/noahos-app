import Foundation

/// What the planner has that other folders have not: its cards (the day's note, This Week and Progress) above its list, whose notes are otherwise those of any list (the
/// development plan is one of them).
nonisolated enum Planner {
    /// The development plan: the note Progress reads its areas from (`GoalsPlan`), which the planner always keeps in its folder: made, empty, if there is none,
    /// and used as it is where it is. The name of one that is made; one that is there is called what it is called.
    static let developmentPlanName = "Development Plan"

    /// What Progress is called, and the title of the view it opens: the year, then Progress (`2026 Progress`).
    static func progressTitle(on date: Date = Date(), calendar: Calendar = .current) -> String { "\(calendar.component(.year, from: date)) Progress" }

    /// The planner folder's icon in the lists of folders: an open book, since it is a folder the app sets apart.
    static let folderSymbol = "book"
    /// The section of a day's note that holds the day's habits, which the planner's first card shows as a checklist (`NotePreview.checklist`).
    static let habitsHeading = "Habits"

    /// The icons before the headings of the planner's cards, Progress's and This Week's.
    static let progressSymbol = "target", focusSymbol = "scope"

    /// The icon before the day's note: the calendar page of the day of the month (`26.calendar`), so that it shows the day.
    static func dayNoteSymbol(on date: Date = Date(), calendar: Calendar = .current) -> String { "\(calendar.component(.day, from: date)).calendar" }
}

nonisolated extension VaultState {
    /// The development plan of `year`: the planner folder's note that `GoalsPlan` takes for it (a pinned one before any other, then the year's). What Progress
    /// reads its areas from, and what Progress opens, so that they are the same note.
    func planNote(in index: VaultIndex, year: Int) -> NoteRecord? {
        let folder = DailyNote.plannerFolder(goals.plannerFolder)
        return GoalsPlan.note(among: index.notes.filter { $0.folder == folder }, year: year, pinned: Set(pins))
    }

    /// The planner's development plan: `planNote` for this year; nil while dailies are not kept, and until there is one.
    func developmentPlan(in index: VaultIndex) -> NoteRecord? {
        plannerFolder == nil ? nil : planNote(in: index, year: Calendar.current.component(.year, from: Date()))
    }
}
