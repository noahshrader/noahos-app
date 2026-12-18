import Foundation

/// Whether the app may read and write the person's reminders.
enum ReminderAccess: Equatable {
    case notDetermined
    case granted
    /// Refused, restricted by the system, or only allowed to add: either way there is nothing to show.
    case denied
}

enum ReminderError: LocalizedError {
    case notFound
    case noList
    case noDueDate

    var errorDescription: String? {
        switch self {
        case .notFound: "That reminder no longer exists."
        case .noList: "There is no reminder list to add it to."
        case .noDueDate: "The reminder has no due date."
        }
    }
}

/// Where reminders live. The Tasks view talks only to this, so that it runs the same on Apple Reminders (`EventKitReminders`)
/// and on the in-memory store the debug build uses to show it without touching anyone's real reminders.
///
/// Every change is addressed by the reminder's own identifier and returns the reminder as stored, which is what the view keeps.
@MainActor protocol ReminderBackend: AnyObject {
    var access: ReminderAccess { get }
    func requestAccess() async -> ReminderAccess

    /// Called whenever the store changes, by this app or by Reminders, another device or a sync.
    var onChange: (() -> Void)? { get set }

    /// The lists new reminders can go in.
    func lists() -> [ReminderList]
    /// The list the system adds new reminders to.
    func defaultList() -> ReminderList?

    /// Every reminder that has a due date, completed or not (`ReminderSchedule.visible` says which are shown).
    func fetch() async throws -> [Reminder]
    func create(_ new: NewReminder) async throws -> Reminder
    func update(id: String, _ edit: ReminderEdit) async throws -> Reminder
    func setCompleted(id: String, _ completed: Bool) async throws -> Reminder
    func delete(id: String) async throws
}
