import EventKit
import Foundation

/// Apple Reminders, through EventKit: the same store the Reminders app uses, so a change made here shows there (and on the
/// person's other devices through iCloud) and the other way round.
///
/// A due date is read and written as plain calendar components, never as an instant, so a reminder due "17 December" stays on
/// the 17th wherever the Mac is.
@MainActor final class EventKitReminders: ReminderBackend {
    private let store = EKEventStore()
    var onChange: (() -> Void)?
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?() }
        }
    }

    // MARK: Access

    var access: ReminderAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func requestAccess() async -> ReminderAccess {
        _ = try? await store.requestFullAccessToReminders()
        return access
    }

    // MARK: Lists

    func lists() -> [ReminderList] {
        store.calendars(for: .reminder).filter(\.allowsContentModifications).map { ReminderList(id: $0.calendarIdentifier, name: $0.title) }
    }

    func defaultList() -> ReminderList? {
        store.defaultCalendarForNewReminders().map { ReminderList(id: $0.calendarIdentifier, name: $0.title) }
    }

    // MARK: Reading

    func fetch() async throws -> [Reminder] {
        store.reset()   // what this process cached before a change would otherwise come back as it was
        let predicate = store.predicateForReminders(in: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { @Sendable fetched in
                continuation.resume(returning: (fetched ?? []).compactMap(Self.reminder(from:)))
            }
        }
    }

    // MARK: Changing

    func create(_ new: NewReminder) async throws -> Reminder {
        guard let calendar = new.listID.flatMap(store.calendar(withIdentifier:)) ?? store.defaultCalendarForNewReminders() else { throw ReminderError.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = new.title
        reminder.notes = new.notes.isEmpty ? nil : new.notes
        reminder.dueDateComponents = Self.components(from: new.due)
        if let rule = new.repeatRule { reminder.addRecurrenceRule(Self.rule(from: rule)) }
        try store.save(reminder, commit: true)
        return try stored(reminder)
    }

    func update(id: String, _ edit: ReminderEdit) async throws -> Reminder {
        let reminder = try item(id)
        if let title = edit.title { reminder.title = title }
        if let notes = edit.notes { reminder.notes = notes.isEmpty ? nil : notes }
        if let due = edit.due { reminder.dueDateComponents = Self.components(from: due) }
        if let listID = edit.listID {
            guard let calendar = store.calendar(withIdentifier: listID) else { throw ReminderError.noList }
            reminder.calendar = calendar
        }
        if edit.changesRepeat {
            reminder.recurrenceRules?.forEach(reminder.removeRecurrenceRule)
            if let rule = edit.repeatRule { reminder.addRecurrenceRule(Self.rule(from: rule)) }
        }
        try store.save(reminder, commit: true)
        return try stored(reminder)
    }

    func setCompleted(id: String, _ completed: Bool) async throws -> Reminder {
        let reminder = try item(id)
        reminder.isCompleted = completed   // EventKit sets or clears the completion date itself
        try store.save(reminder, commit: true)
        return try stored(reminder)
    }

    func delete(id: String) async throws {
        try store.remove(try item(id), commit: true)
    }

    // MARK: EventKit <-> values

    private func item(_ id: String) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw ReminderError.notFound }
        return reminder
    }

    /// The reminder as the store now has it.
    private func stored(_ reminder: EKReminder) throws -> Reminder {
        guard let value = Self.reminder(from: reminder) else { throw ReminderError.noDueDate }
        return value
    }

    nonisolated static func reminder(from r: EKReminder) -> Reminder? {
        guard let components = r.dueDateComponents, let due = due(from: components) else { return nil }
        return Reminder(
            id: r.calendarItemIdentifier, title: r.title ?? "", notes: r.notes ?? "",
            list: r.calendar.map { ReminderList(id: $0.calendarIdentifier, name: $0.title) },
            due: due, isCompleted: r.isCompleted, priority: r.priority, repeatRule: repeatRule(r.recurrenceRules)
        )
    }

    nonisolated static func due(from components: DateComponents) -> ReminderDue? {
        var c = components
        // A time pinned to another zone is shown at what it is here, as Reminders does.
        if c.hour != nil, let zone = c.timeZone, zone != Calendar.current.timeZone {
            var there = Calendar(identifier: .gregorian)
            there.timeZone = zone
            if let date = there.date(from: c) { c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date) }
        }
        guard let year = c.year, let month = c.month, let day = c.day else { return nil }
        return ReminderDue(day: CalendarDay(year: year, month: month, day: day), time: c.hour.map { TimeOfDay(hour: $0, minute: c.minute ?? 0) })
    }

    nonisolated static func components(from due: ReminderDue) -> DateComponents {
        DateComponents(calendar: Calendar.current, year: due.day.year, month: due.day.month, day: due.day.day, hour: due.time?.hour, minute: due.time?.minute)
    }

    nonisolated static func repeatRule(_ rules: [EKRecurrenceRule]?) -> ReminderRepeat? {
        guard let rules, let first = rules.first else { return nil }
        let frequency: RepeatFrequency = switch first.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        @unknown default: .daily
        }
        var rule = ReminderRepeat(frequency: frequency, interval: max(1, first.interval))
        rule.weekdays = Set((first.daysOfTheWeek ?? []).map { $0.dayOfTheWeek.rawValue })
        if let end = first.recurrenceEnd {
            if end.occurrenceCount > 0 { rule.end = .after(end.occurrenceCount) }
            else if let date = end.endDate { rule.end = .on(CalendarDay(date)) }
        }
        let expressible = rules.count == 1
            && (first.daysOfTheWeek ?? []).allSatisfy { $0.weekNumber == 0 } && (frequency == .weekly || first.daysOfTheWeek == nil)
            && first.daysOfTheMonth == nil && first.monthsOfTheYear == nil && first.weeksOfTheYear == nil
            && first.daysOfTheYear == nil && first.setPositions == nil
        rule.isCustom = !expressible
        return rule
    }

    nonisolated static func rule(from rule: ReminderRepeat) -> EKRecurrenceRule {
        let frequency: EKRecurrenceFrequency = switch rule.frequency {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        }
        let days = rule.frequency == .weekly && !rule.weekdays.isEmpty
            ? rule.weekdays.sorted().compactMap(EKWeekday.init(rawValue:)).map { EKRecurrenceDayOfWeek($0) } : nil
        let end: EKRecurrenceEnd? = switch rule.end {
        case .never: nil
        case .after(let count): EKRecurrenceEnd(occurrenceCount: max(1, count))
        case .on(let day): EKRecurrenceEnd(end: day.adding(days: 1).date().addingTimeInterval(-1))   // through the end of that day
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: max(1, rule.interval), daysOfTheWeek: days, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end)
    }
}
