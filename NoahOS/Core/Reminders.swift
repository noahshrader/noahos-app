import Foundation

// The Tasks view's model: reminders as plain values, so that grouping them by day (`ReminderSchedule`) can be tested without
// EventKit. EventKit's own types never leave `EventKitReminders`.

/// A calendar day, with no time and no time zone: the day a reminder is due, which must not shift when the Mac changes zone.
nonisolated struct CalendarDay: Hashable, Comparable, Sendable {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1, month: c.month ?? 1, day: c.day ?? 1)
    }

    static func < (a: CalendarDay, b: CalendarDay) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    /// The start of the day.
    func date(in calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0)
    }

    func adding(days: Int, in calendar: Calendar = .current) -> CalendarDay {
        CalendarDay(calendar.date(byAdding: .day, value: days, to: date(in: calendar)) ?? date(in: calendar), calendar: calendar)
    }

    var firstOfMonth: CalendarDay { CalendarDay(year: year, month: month, day: 1) }

    func adding(months: Int, in calendar: Calendar = .current) -> CalendarDay {
        CalendarDay(calendar.date(byAdding: .month, value: months, to: firstOfMonth.date(in: calendar)) ?? date(in: calendar), calendar: calendar).firstOfMonth
    }

    /// The last day of this day's month.
    func endOfMonth(in calendar: Calendar = .current) -> CalendarDay {
        adding(months: 1, in: calendar).adding(days: -1, in: calendar)
    }

    /// Days from `other` to this one.
    func days(since other: CalendarDay, in calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: other.date(in: calendar), to: date(in: calendar)).day ?? 0
    }

    /// The day's key, `2026-12-17`: what ids and sections are named by.
    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

/// A time of day, on a 24-hour clock.
nonisolated struct TimeOfDay: Hashable, Comparable, Sendable {
    var hour: Int
    var minute: Int

    static func < (a: TimeOfDay, b: TimeOfDay) -> Bool { (a.hour, a.minute) < (b.hour, b.minute) }
}

/// When a reminder is due: a day, and a time unless it is due all day.
nonisolated struct ReminderDue: Hashable, Sendable {
    var day: CalendarDay
    var time: TimeOfDay?
}

nonisolated struct ReminderList: Hashable, Identifiable, Sendable {
    let id: String
    var name: String
}

nonisolated enum RepeatFrequency: String, CaseIterable, Sendable { case daily, weekly, monthly, yearly }

nonisolated enum RepeatEnd: Hashable, Sendable {
    case never
    case after(Int)
    case on(CalendarDay)
}

/// How a reminder repeats, as far as the details editor can say it.
nonisolated struct ReminderRepeat: Hashable, Sendable {
    var frequency: RepeatFrequency
    var interval = 1
    /// For weekly repeats: the weekdays, as `Calendar` numbers them (1 is Sunday).
    var weekdays: Set<Int> = []
    var end: RepeatEnd = .never
    /// A rule the editor cannot say (several rules, days of the month, "the second Tuesday"). It is shown as it is and kept
    /// untouched unless the person picks another repeat.
    var isCustom = false
}

/// A reminder that has a due date. Reminders without one are not shown, as in the Obsidian plugin's Tasks view.
nonisolated struct Reminder: Hashable, Identifiable, Sendable {
    let id: String
    var title: String
    var notes: String
    var list: ReminderList?
    var due: ReminderDue
    var isCompleted: Bool
    /// EventKit's: 1...4 high, 5 medium, 6...9 low, 0 none.
    var priority: Int
    var repeatRule: ReminderRepeat?

    var day: CalendarDay { due.day }
    var isRecurring: Bool { repeatRule != nil }
}

/// A reminder to create.
nonisolated struct NewReminder: Sendable {
    var title: String
    var notes = ""
    var due: ReminderDue
    /// `nil` is the system's default list.
    var listID: String?
    var repeatRule: ReminderRepeat?
}

/// What to change in a reminder; a field left `nil` stays as it is.
nonisolated struct ReminderEdit: Sendable {
    var title: String?
    var notes: String?
    var due: ReminderDue?
    var listID: String?
    /// Set to change how it repeats; `repeatRule` `nil` then stops it repeating.
    var changesRepeat = false
    var repeatRule: ReminderRepeat?

    var isEmpty: Bool { title == nil && notes == nil && due == nil && listID == nil && !changesRepeat }
}
