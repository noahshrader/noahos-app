import Foundation

nonisolated extension WorkspaceState {
    /// Workspace-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// Whether `place` is the planner folder, while dailies are kept: its list has the cards above it, and its folders after its notes.
    func isPlanner(_ place: SidebarItem?) -> Bool { plannerFolder.map { place == .folder($0) } ?? false }

    /// Whether `place` is the planner folder or a folder inside it (a year), while dailies are kept: its list has the planner's days at the top (`PlannerDays`).
    func isInPlanner(_ place: SidebarItem?) -> Bool {
        guard let planner = plannerFolder, case .folder(let folder)? = place else { return false }
        return FolderPath.isWithin(folder, folder: planner)
    }

    /// The note of the day `date` is in (`DailyNote.note`): nil while dailies are not kept, and until the note is made.
    func daysNote(in index: WorkspaceIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        plannerFolder == nil ? nil : DailyNote.note(on: DailyNote.day(for: date, calendar: calendar), planner: goals.plannerFolder, in: index)
    }
}
