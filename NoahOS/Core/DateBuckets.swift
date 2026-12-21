import Foundation

/// Apple Notes style section titles for a note list sorted by date, asked for each note in turn. The day boundaries are worked out once for a list
/// (for the `now` it is made at), and a month once for the notes that are in it, not once for every note.
nonisolated struct DateBuckets {
    private let calendar: Calendar
    private let today: Date, yesterday: Date, sixDaysAgo: Date, twentyNineDaysAgo: Date      // where those days begin
    private let year: Int
    /// The month the last date was in, and what it is called: a list is in date order, so the next date is nearly always in it, and the calendar is asked
    /// only when one is not.
    private var month: (range: Range<Date>, name: String)?

    init(now: Date = Date(), calendar: Calendar = .current) {
        self.calendar = calendar
        func start(daysAgo: Int) -> Date {
            let today = calendar.startOfDay(for: now)
            return daysAgo == 0 ? today : calendar.startOfDay(for: calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today)
        }
        today = start(daysAgo: 0); yesterday = start(daysAgo: 1); sixDaysAgo = start(daysAgo: 6); twentyNineDaysAgo = start(daysAgo: 29)
        year = calendar.component(.year, from: now)
    }

    /// Today (and later: a date slightly in the future is clock skew or a sync), Yesterday, the days before them up to a week and a month back,
    /// then the date's month, with its year unless it is this year's.
    mutating func title(for date: Date) -> String {
        if date >= today { return "Today" }
        if date >= yesterday { return "Yesterday" }
        if date >= sixDaysAgo { return "Previous 7 Days" }
        if date >= twentyNineDaysAgo { return "Previous 30 Days" }
        if let month, month.range.contains(date) { return month.name }
        let style = Date.FormatStyle(locale: .current, calendar: calendar, timeZone: calendar.timeZone)      // in the calendar the months are counted in
        let name = calendar.component(.year, from: date) == year ? date.formatted(style.month(.wide)) : date.formatted(style.month(.wide).year())
        if let interval = calendar.dateInterval(of: .month, for: date) { month = (interval.start..<interval.end, name) }
        return name
    }
}
