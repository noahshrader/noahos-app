import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// The note of the day `date` is in, for the list of the planner folder to show above its folders (`DailyNote.listHeading`), where `place` is that
    /// folder (while dailies are kept) and the note is in the vault; nil anywhere else, and until the note is made.
    func dailyNoteListed(in place: SidebarItem?, of index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        guard let planner = plannerFolder, place == .folder(planner) else { return nil }
        return index.notesByID[dailyNotePath(on: date, calendar: calendar)]
    }
}

nonisolated extension DailyNote {
    /// The heading of the section of the planner folder's list that has the day's note (`VaultState.dailyNoteListed`).
    static let listHeading = "Daily Note"
}
