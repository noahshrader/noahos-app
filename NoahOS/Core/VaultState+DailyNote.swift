import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// Whether `place` is the planner folder, while dailies are kept: its list has a first section (`plannerSection`), its folders after its notes, and the Timeline.
    func isPlanner(_ place: SidebarItem?) -> Bool { plannerFolder.map { place == .folder($0) } ?? false }

    /// The note of the day `date` is in, for the list of the planner folder to show in its first section (it is in the year's folder, not in the
    /// planner folder itself), where `place` is that folder (while dailies are kept) and the note is in the vault; nil anywhere else, and until the note is made.
    func dailyNoteListed(in place: SidebarItem?, of index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        guard isPlanner(place) else { return nil }
        return index.notesByID[dailyNotePath(on: date, calendar: calendar)]
    }
}
