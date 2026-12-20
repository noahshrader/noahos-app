import Foundation

nonisolated extension VaultState {
    /// Vault-relative path of the daily note of the day `date` is in, in the year's folder in the planner folder (`DailyNote.path`): where it is
    /// made, and where to look for it.
    func dailyNotePath(on date: Date = Date(), calendar: Calendar = .current) -> String {
        DailyNote.path(for: date, planner: goals.plannerFolder, calendar: calendar)
    }
}
