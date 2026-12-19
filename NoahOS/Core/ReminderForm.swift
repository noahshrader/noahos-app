import Foundation

/// What a reminder's details form holds while it is open, and what it makes of it: the same on the Mac (a popover) and the phone
/// (a sheet). Nothing changes in the store until the form is saved, and only what was changed is sent.
nonisolated struct ReminderForm: Equatable {
    nonisolated enum Repetition: Hashable {
        case never, every(RepeatFrequency), custom

        var frequency: RepeatFrequency? {
            if case .every(let frequency) = self { frequency } else { nil }
        }
    }

    nonisolated enum Ending: Hashable { case never, after, on }

    let reminder: Reminder
    var title: String
    var listID: String
    var date: Date
    var hasTime: Bool
    var time: Date
    var repetition: Repetition
    var interval: Int
    var weekdays: Set<Int>
    var ending: Ending
    var count: Int
    var endDate: Date
    var notes: String

    init(reminder: Reminder) {
        self.reminder = reminder
        let calendar = Calendar.current
        title = reminder.title
        listID = reminder.list?.id ?? ""
        date = reminder.day.date()
        hasTime = reminder.due.time != nil
        time = calendar.date(bySettingHour: reminder.due.time?.hour ?? 9, minute: reminder.due.time?.minute ?? 0, second: 0, of: Date()) ?? Date()
        let rule = reminder.repeatRule
        repetition = rule.map { $0.isCustom ? .custom : .every($0.frequency) } ?? .never
        interval = rule?.interval ?? 1
        weekdays = rule?.weekdays ?? []
        var ending = Ending.never, count = 10, endDate = reminder.day.adding(days: 30).date()   // what the other two start from
        switch rule?.end ?? .never {
        case .never: break
        case .after(let n): ending = .after; count = n
        case .on(let day): ending = .on; endDate = day.date()
        }
        self.ending = ending; self.count = count; self.endDate = endDate
        notes = reminder.notes
    }

    /// The weekdays (1 is Sunday) in the order the person's calendar starts the week.
    static var orderedWeekdays: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    /// What the form now says about repeating (`nil`: not at all). A custom rule the form cannot edit stays as it was.
    var repeatRule: ReminderRepeat? {
        if repetition == .custom { return reminder.repeatRule }
        guard let frequency = repetition.frequency else { return nil }
        var rule = ReminderRepeat(frequency: frequency, interval: interval)
        if frequency == .weekly { rule.weekdays = weekdays }   // none means the weekday it is due, which follows the date
        switch ending {
        case .never: rule.end = .never
        case .after: rule.end = .after(count)
        case .on: rule.end = .on(CalendarDay(endDate))
        }
        return rule
    }

    /// The changes the form makes to the reminder it was made from: only what differs from it.
    var change: ReminderEdit { change(from: reminder) }

    /// The changes the form makes to `reminder`, which is that reminder as it is now (a form that is saved as it is edited has been saved
    /// in part already): only what differs from it.
    func change(from reminder: Reminder) -> ReminderEdit {
        var change = ReminderEdit()
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, title != reminder.title { change.title = title }
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes != reminder.notes { change.notes = notes }
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        let due = ReminderDue(day: CalendarDay(date), time: hasTime ? TimeOfDay(hour: clock.hour ?? 0, minute: clock.minute ?? 0) : nil)
        if due != reminder.due { change.due = due }
        if !listID.isEmpty, listID != reminder.list?.id { change.listID = listID }
        if repeatRule != reminder.repeatRule { change.changesRepeat = true; change.repeatRule = repeatRule }
        return change
    }
}

nonisolated extension RepeatFrequency {
    /// "Daily", as the repeat picker names it.
    var adverb: String {
        switch self { case .daily: "Daily"; case .weekly: "Weekly"; case .monthly: "Monthly"; case .yearly: "Yearly" }
    }

    /// "day", as in "every 2 days".
    var unit: String {
        switch self { case .daily: "day"; case .weekly: "week"; case .monthly: "month"; case .yearly: "year" }
    }
}

nonisolated extension TimeOfDay {
    /// "9:30 AM", or as the person's region writes a time.
    var formatted: String {
        (Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
    }
}
