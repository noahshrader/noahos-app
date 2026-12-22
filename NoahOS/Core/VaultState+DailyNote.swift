import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }

    /// Whether `place` is the planner folder, while dailies are kept: its list has a first section (`plannerSection`), its folders after its notes, and the Timeline.
    func isPlanner(_ place: SidebarItem?) -> Bool { plannerFolder.map { place == .folder($0) } ?? false }

    /// While the list shows a folder inside the planner folder (the years, and what is in them), the folder above it, which the list's back button goes to:
    /// the planner folder's own list has its folders in it, so the way down has a way back up. Nil anywhere else.
    func plannerParent(of place: SidebarItem?) -> String? {
        guard let planner = plannerFolder, case .folder(let path)? = place, path != planner, FolderPath.isWithin(path, folder: planner) else { return nil }
        return FolderPath.parent(of: path)
    }

    /// The note of the day `date` is in, for the list of the planner folder to show in its first section (it is in the year's folder, not in the
    /// planner folder itself), where `place` is that folder (while dailies are kept) and the note is in the vault; nil anywhere else, and until the note is made.
    func dailyNoteListed(in place: SidebarItem?, of index: VaultIndex, on date: Date = Date(), calendar: Calendar = .current) -> NoteRecord? {
        guard isPlanner(place) else { return nil }
        return index.notesByID[dailyNotePath(on: date, calendar: calendar)]
    }
}
