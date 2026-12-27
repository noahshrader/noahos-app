import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// Whether `place` is the planner folder, while dailies are kept: its list has the cards above it, its folders after its notes, and the Timeline.
    func isPlanner(_ place: SidebarItem?) -> Bool { plannerFolder.map { place == .folder($0) } ?? false }

    /// The note of the day `date`, in its year's folder, for the planner's first card: nil while dailies are not kept, and until the note is made.
    func daysNote(in index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        plannerFolder == nil ? nil : index.notesByID[dailyNotePath(on: date, calendar: calendar)]
    }
}
