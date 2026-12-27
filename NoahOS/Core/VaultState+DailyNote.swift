import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// Whether `place` is the planner folder, while dailies are kept: its list has the cards above it, its folders after its notes, and the Timeline.
    func isPlanner(_ place: SidebarItem?) -> Bool { plannerFolder.map { place == .folder($0) } ?? false }

    /// The latest day's note, the one the app pinned (`DailyNoteSettings.pinnedDay`), while it is still pinned and dailies are kept: the planner folder's list shows it among its pinned notes,
    /// though it is in the year's folder. Nil once the person unpins it, and while the planner is off.
    func pinnedDaysNote(in index: VaultIndex) -> NoteRecord? {
        guard plannerFolder != nil, let day = dailyNote.pinnedDay else { return nil }
        return pins.first { FolderPath.name(of: $0) == day + NotePath.suffix }.flatMap { index.notesByID[$0] }
    }

    /// The note of the day `date`, in its year's folder, for the planner's first card: nil while dailies are not kept, and until the note is made.
    func daysNote(in index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        plannerFolder == nil ? nil : index.notesByID[dailyNotePath(on: date, calendar: calendar)]
    }
}
