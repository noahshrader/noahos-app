import Foundation

/// What the planner folder has that other folders have not: the development plan it keeps, and its icons.
nonisolated enum Planner {
    /// The development plan: the note Home reads its areas from (`GoalsPlan`), which the planner always keeps in its folder: made, empty, if there is none,
    /// and used as it is where it is. The name of one that is made; one that is there is called what it is called.
    static let developmentPlanName = "Development Plan"

    /// The planner folder's icon in the lists of folders and the phone's tab: a notebook, since it is a folder the app sets apart.
    static let folderSymbol = "text.book.closed"

    /// The symbol of an area of improvement by what it is called (the plan's seven, and what is like them), all outlines of one weight so that they sit together; a circle of dots for one it does not know.
    static func areaSymbol(for area: String) -> String {
        let name = area.lowercased()
        let known: [(words: [String], symbol: String)] = [
            (["mental", "mind"], "brain.head.profile"), (["design", "product", "craft"], "pencil.and.outline"), (["physical", "health", "body", "fitness"], "heart"),
            (["financ", "money", "wealth"], "chart.line.uptrend.xyaxis"), (["family", "home"], "house"), (["contribut", "giving", "community"], "hands.sparkles"),
            (["relationship", "friend", "social"], "person.2"),
        ]
        return known.first { entry in entry.words.contains { name.contains($0) } }?.symbol ?? "circle.grid.2x2"
    }
}

nonisolated extension WorkspaceState {
    /// The development plan of `year`: the planner folder's note that `GoalsPlan` takes for it (a pinned one before any other, then the year's). What Home
    /// reads its areas from.
    func planNote(in index: WorkspaceIndex, year: Int) -> NoteRecord? {
        let folder = DailyNote.plannerFolder(goals.plannerFolder)
        return GoalsPlan.note(among: index.notes.filter { $0.folder == folder }, year: year, pinned: Set(pins))
    }

    /// The planner's development plan: `planNote` for this year; nil while dailies are not kept, and until there is one.
    func developmentPlan(in index: WorkspaceIndex) -> NoteRecord? {
        plannerFolder == nil ? nil : planNote(in: index, year: Calendar.current.component(.year, from: Date()))
    }
}
