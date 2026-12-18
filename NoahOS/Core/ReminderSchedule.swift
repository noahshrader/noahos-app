import Foundation

/// One heading of the Tasks view and the reminders under it.
nonisolated struct ReminderSection: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case pastDue = "past-due", today, tomorrow, day, month, later }

    let kind: Kind
    /// Stable across refreshes (`day-2026-12-17`, `month-2026-12`), so that a section keeps its place when its reminders change.
    let id: String
    /// "Past Due", "Today", "Tomorrow", a weekday, a month.
    let title: String
    /// The date shown beside a day's title ("Dec 17, 2026").
    let dateLabel: String?
    /// The day a reminder added to this section, or dropped on it, is due: the day itself, a month's last day, or today for
    /// Past Due. `nil` where nothing can be added or dropped (Later).
    let defaultDay: CalendarDay?
    var reminders: [Reminder]

    /// Past Due holds what is already late, so nothing is dropped into it.
    var acceptsDrops: Bool { kind != .pastDue && defaultDay != nil }
}

/// A day a reminder can be put on by name (see `ReminderSchedule.destinations`): a day of the coming week, or a month, which stands for
/// its last day.
nonisolated struct ReminderDestination: Identifiable, Equatable, Sendable {
    let kind: ReminderSection.Kind
    let id: String
    /// "Today", "Tomorrow", a weekday, a month.
    let title: String
    /// The date shown beside a day's title ("Dec 17, 2026").
    let dateLabel: String?
    let day: CalendarDay

    /// The destination that is `day`, if any: the day itself, or the month whose last day it is.
    static func matching(_ day: CalendarDay, in destinations: [ReminderDestination]) -> ReminderDestination? {
        destinations.first { $0.day == day }
    }
}

/// What a details form's Date menu has chosen: one of the destinations, or Custom, a date of its own. A date that is on no destination
/// is Custom whatever was chosen; Custom chosen on a date that is on one stays Custom, so that its date can be picked.
nonisolated struct ReminderDateChoice: Equatable, Sendable {
    static let customID = "custom"
    private(set) var choseCustom = false
    /// Whether Custom had been chosen before it was last, which `revertCustom` goes back to.
    private var choseCustomBefore = false

    /// The id of what the menu shows as chosen.
    func selection(for date: Date, among destinations: [ReminderDestination]) -> String {
        if !choseCustom, let destination = ReminderDestination.matching(CalendarDay(date), in: destinations) { return destination.id }
        return Self.customID
    }

    func isCustom(_ date: Date, among destinations: [ReminderDestination]) -> Bool {
        selection(for: date, among: destinations) == Self.customID
    }

    /// A destination puts the date on its day (a month on its last), keeping the time; Custom leaves the date as it is.
    mutating func select(_ id: String, date: inout Date, among destinations: [ReminderDestination]) {
        if id == Self.customID {
            chooseCustom()
        } else {
            choseCustom = false
            if let destination = destinations.first(where: { $0.id == id }) { date = destination.day.date() }
        }
    }

    mutating func chooseCustom() {
        choseCustomBefore = choseCustom
        choseCustom = true
    }

    /// The date was not given after all: Custom is as it was before it was chosen.
    mutating func revertCustom() { choseCustom = choseCustomBefore }
}

/// How reminders fall into the Tasks view: Past Due, then today, tomorrow and the five days after, then a section for each
/// month of the year ahead, and what each does with late and completed reminders.
nonisolated enum ReminderSchedule {
    /// Today and the six days after it are shown one by one; further out the days are gathered by month.
    static let weekLength = 7
    /// How many months are laid out, empty or not: the rest of this one (or, if the week reaches its end, the next) and a year after.
    static let monthCount = 13

    /// What the view shows: completed reminders only from today on, so that what was finished yesterday is gone, and what is
    /// still open and late stays (in Past Due).
    static func visible(_ reminders: [Reminder], today: CalendarDay) -> [Reminder] {
        reminders.filter { !$0.isCompleted || $0.day >= today }
    }

    /// Open, late, not repeating: these move to today, keeping their time. A repeating one is left where it is, since moving
    /// it would shift all of its occurrences.
    static func pastDueMoves(_ reminders: [Reminder], today: CalendarDay) -> [(reminder: Reminder, due: ReminderDue)] {
        reminders.compactMap { r in
            guard !r.isCompleted, !r.isRecurring, r.day < today else { return nil }
            return (r, ReminderDue(day: today, time: r.due.time))
        }
    }

    /// Open before completed; then those with a time before those without, by time; then by priority (1 first, none last);
    /// then by title.
    static func sorted(_ reminders: [Reminder]) -> [Reminder] {
        reminders.sorted { a, b in
            if a.isCompleted != b.isCompleted { return !a.isCompleted }
            if (a.due.time != nil) != (b.due.time != nil) { return a.due.time != nil }
            if let x = a.due.time, let y = b.due.time, x != y { return x < y }
            if a.priority != b.priority { return a.priority == 0 ? false : b.priority == 0 ? true : a.priority < b.priority }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    /// A person's own order within a section: the reminders named in `ids` first, in that order, then any others as they were.
    /// Open and completed ones are ordered apart, open first, so a done reminder never rises above an open one.
    static func ordered(_ reminders: [Reminder], by ids: [String]?) -> [Reminder] {
        guard let ids, !ids.isEmpty else { return reminders }
        func apply(_ subset: [Reminder]) -> [Reminder] {
            let byID = Dictionary(subset.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var seen = Set<String>()
            let named = ids.compactMap { id in byID[id].flatMap { seen.insert(id).inserted ? $0 : nil } }
            return named + subset.filter { !seen.contains($0.id) }
        }
        return apply(reminders.filter { !$0.isCompleted }) + apply(reminders.filter(\.isCompleted))
    }

    /// The days a reminder can be put on by name: today, tomorrow and the five days after, then a month for each of the year ahead.
    /// A month stands for its last day. This is the layout of the Tasks view without anything in it, and what a reminder's date is
    /// chosen from.
    static func destinations(today: CalendarDay, calendar: Calendar = .current, locale: Locale = .current) -> [ReminderDestination] {
        func format(_ day: CalendarDay, _ build: (Date.FormatStyle) -> Date.FormatStyle) -> String {
            day.date(in: calendar).formatted(build(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)))
        }
        var result: [ReminderDestination] = []
        for offset in 0..<weekLength {
            let day = today.adding(days: offset, in: calendar)
            let (kind, title): (ReminderSection.Kind, String) = switch offset {
            case 0: (.today, "Today")
            case 1: (.tomorrow, "Tomorrow")
            default: (.day, format(day) { $0.weekday(.wide) })
            }
            result.append(ReminderDestination(kind: kind, id: "\(kind.rawValue)-\(day.key)", title: title,
                                              dateLabel: format(day) { $0.month(.abbreviated).day().year() }, day: day))
        }
        // The month the week ends in has its own entry only if the week stops short of the month's end.
        let thisMonth = today.firstOfMonth
        let firstMonth = result.contains { $0.day == today.endOfMonth(in: calendar) } ? 1 : 0
        for index in 0..<monthCount {
            let start = thisMonth.adding(months: firstMonth + index, in: calendar)
            result.append(ReminderDestination(kind: .month, id: "month-\(start.key.prefix(7))", title: format(start) { $0.month(.wide).year() },
                                              dateLabel: nil, day: start.endOfMonth(in: calendar)))
        }
        return result
    }

    static func sections(for reminders: [Reminder], today: CalendarDay, calendar: Calendar = .current, locale: Locale = .current) -> [ReminderSection] {
        let byDay = Dictionary(grouping: reminders, by: \.day)
        let layout = destinations(today: today, calendar: calendar, locale: locale)
        var sections: [ReminderSection] = []
        var claimed = Set<CalendarDay>()   // the days that have a section of their own, which the months leave out

        let late = byDay.filter { $0.key < today }
        late.keys.forEach { claimed.insert($0) }
        sections.append(ReminderSection(kind: .pastDue, id: "past-due", title: "Past Due", dateLabel: nil, defaultDay: today, reminders: sorted(late.values.flatMap { $0 })))
        layout.filter { $0.kind != .month }.forEach { claimed.insert($0.day) }

        for destination in layout {
            let inSection: [Reminder]
            if destination.kind == .month {
                let start = destination.day.firstOfMonth
                inSection = byDay.filter { $0.key >= start && $0.key <= destination.day && !claimed.contains($0.key) }.values.flatMap { $0 }
            } else {
                inSection = byDay[destination.day] ?? []
            }
            sections.append(ReminderSection(kind: destination.kind, id: destination.id, title: destination.title, dateLabel: destination.dateLabel,
                                            defaultDay: destination.day, reminders: sorted(inSection)))
        }

        // Past the last month, so that nothing due is ever left out of the view.
        let lastDay = layout.last?.day ?? today
        let beyond = byDay.filter { $0.key > lastDay }
        if !beyond.isEmpty {
            sections.append(ReminderSection(kind: .later, id: "later", title: "Later", dateLabel: nil, defaultDay: nil, reminders: sorted(beyond.values.flatMap { $0 })))
        }
        return sections
    }

    /// What the view lists: Past Due only when something is late, every other section always.
    static func displayed(_ sections: [ReminderSection]) -> [ReminderSection] {
        sections.filter { $0.kind != .pastDue || !$0.reminders.isEmpty }
    }
}
