import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// Whether `place` is the planner folder, while dailies are kept: its list has the cards above it, its folders after its notes, and the Timeline.
    func isPlanner(_ place: SidebarItem?) -> Bool { plannerFolder.map { place == .folder($0) } ?? false }

    /// Whether `place` is the planner folder or a folder inside it (a year), while dailies are kept: its list has the planner's days at the top (`PlannerDays`).
    func isInPlanner(_ place: SidebarItem?) -> Bool {
        guard let planner = plannerFolder, case .folder(let folder)? = place else { return false }
        return FolderPath.isWithin(folder, folder: planner)
    }

    /// The latest day's note, the one the app pinned (`DailyNoteSettings.pinnedDay`), while it is still pinned and dailies are kept: the planner folder's list shows it among its pinned notes,
    /// though it is in the year's folder. Nil once the person unpins it, and while the planner is off.
    func pinnedDaysNote(in index: VaultIndex) -> NoteRecord? {
        guard plannerFolder != nil, let day = dailyNote.pinnedDay else { return nil }
        return pins.first { DailyNote.day(ofTitle: NotePath.title(of: $0))?.key == day }.flatMap { index.notesByID[$0] }
    }

    /// The note of the day `date` is in (`DailyNote.note`): nil while dailies are not kept, and until the note is made.
    func daysNote(in index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        plannerFolder == nil ? nil : DailyNote.note(on: DailyNote.day(for: date, calendar: calendar), planner: goals.plannerFolder, in: index)
    }
}
