#if DEBUG
import Foundation

/// Debug builds only: reminders held in memory, so the Tasks view can be run, shown and tested without anyone's real reminders.
/// `-devReminders` selects it at launch (see `TasksModel.makeDefault`). It answers the way the store does: it hands back what it
/// holds and tells its listener after every change.
@MainActor final class FakeReminders: ReminderBackend {
    var access: ReminderAccess
    var onChange: (() -> Void)?
    private(set) var items: [Reminder]
    /// Makes the next change fail, to see a change taken back.
    var failNext = false
    private var nextID = 100
    private let all = [ReminderList(id: "personal", name: "Personal"), ReminderList(id: "work", name: "Work")]

    init(access: ReminderAccess = .granted, today: CalendarDay = CalendarDay(Date()), seeded: Bool = true) {
        self.access = access
        let personal = all[0], work = all[1]
        func make(_ id: String, _ title: String, _ offset: Int, at time: TimeOfDay? = nil, list: ReminderList? = nil, priority: Int = 0, done: Bool = false, repeating: Bool = false) -> Reminder {
            Reminder(id: id, title: title, notes: "", list: list ?? personal, due: ReminderDue(day: today.adding(days: offset), time: time), isCompleted: done, priority: priority, repeatRule: repeating ? ReminderRepeat(frequency: .weekly, weekdays: [1]) : nil)
        }
        items = seeded ? [
            make("1", "Renew passport", -5),
            make("2", "Water the plants", -3, repeating: true),
            make("3", "Review Q1 roadmap", 0, at: TimeOfDay(hour: 9, minute: 30), list: work, priority: 1),
            make("4", "Send invoice to Acme", 0, list: work),
            make("5", "Call Mom", 0, at: TimeOfDay(hour: 18, minute: 0)),
            make("6", "Buy groceries", 0, done: true),
            make("7", "Dentist", 1, at: TimeOfDay(hour: 8, minute: 15)),
            make("8", "Draft the long-form proposal for the design systems working group and circulate it before the offsite", 2, list: work),
            make("9", "Book flights", 3),
            make("10", "Stretch", 5, repeating: true),
            make("11", "Submit expense report", 20, list: work),
            make("12", "Renew car registration", 60),
            make("13", "Annual review", 200, list: work),
            make("14", "Passport expires", 800),
        ] : []
    }

    func requestAccess() async -> ReminderAccess { if access == .notDetermined { access = .granted }; return access }
    func lists() -> [ReminderList] { all }
    func defaultList() -> ReminderList? { all.first }

    func fetch() async throws -> [Reminder] { items }

    private func failIfAsked() throws {
        if failNext { failNext = false; throw ReminderError.notFound }
    }

    func create(_ new: NewReminder) async throws -> Reminder {
        try failIfAsked()
        nextID += 1
        let list = all.first { $0.id == new.listID } ?? all[0]
        let r = Reminder(id: "\(nextID)", title: new.title, notes: new.notes, list: list, due: new.due, isCompleted: false, priority: 0, repeatRule: new.repeatRule)
        items.append(r)
        changed()
        return r
    }

    func update(id: String, _ edit: ReminderEdit) async throws -> Reminder {
        try failIfAsked()
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw ReminderError.notFound }
        if let title = edit.title { items[index].title = title }
        if let notes = edit.notes { items[index].notes = notes }
        if let due = edit.due { items[index].due = due }
        if let list = edit.listID.flatMap({ id in all.first { $0.id == id } }) { items[index].list = list }
        if edit.changesRepeat { items[index].repeatRule = edit.repeatRule }
        changed()
        return items[index]
    }

    func setCompleted(id: String, _ completed: Bool) async throws -> Reminder {
        try failIfAsked()
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw ReminderError.notFound }
        items[index].isCompleted = completed
        changed()
        return items[index]
    }

    func delete(id: String) async throws {
        try failIfAsked()
        guard items.contains(where: { $0.id == id }) else { throw ReminderError.notFound }
        items.removeAll { $0.id == id }
        changed()
    }

    private func changed() { onChange?() }

    /// A change made by someone else (Reminders, another device): the store changes and tells its listener.
    func changeExternally(_ id: String, _ change: (inout Reminder) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        changed()
    }
}
#endif
