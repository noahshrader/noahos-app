import Foundation

/// The Timeline: the stretches of the person's life as a row of dots under the date on Home (`TimelineDots`). What is here is what it is made of, with no
/// drawing: the settings, and the life's markers.

/// What the Timeline needs of the person: when they were born and how old they mean to get, for the dots that show how much of their life is behind them.
/// Kept in the workspace's state, so that the Mac and the phone have the same.
nonisolated struct TimelineSettings: Codable, Equatable, Sendable {
    static let defaultEndingAge = 80
    /// The ages the person can say they mean to get to.
    static let endingAges = 1...120

    /// The day they were born (`2026-12-16`); none until they say, and then there are no dots.
    var birthday: String?
    var endingAge = TimelineSettings.defaultEndingAge

    init() {}

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads; an age that is no use is the default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        birthday = try c.decodeIfPresent(String.self, forKey: .birthday)
        let age = try c.decodeIfPresent(Int.self, forKey: .endingAge) ?? Self.defaultEndingAge
        endingAge = age > 0 ? age : Self.defaultEndingAge
    }

    /// The birthday as a day, nil where there is none or it is not a day.
    var birthDay: CalendarDay? { birthday.flatMap(CalendarDay.init(key:)) }

    /// The dots of the person's life, with how far `day` is through each: none until they have said when they were born.
    func markers(on day: CalendarDay) -> [TimelineLifeMarker] { TimelineLife.markers(birthday: birthDay, endingAge: endingAge, on: day) }
}

nonisolated extension CalendarDay {
    /// The day a key (`2026-12-16`) names; nil for anything else, or for a day that is not on the calendar (`2026-02-30`).
    init?(key: String) {
        let parts = key.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let candidate = CalendarDay(year: year, month: month, day: day)
        guard Self.utcCalendar.dateComponents([.year, .month, .day], from: candidate.utcDate) == DateComponents(year: year, month: month, day: day) else { return nil }
        self = candidate
    }

    fileprivate static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// The start of the day in UTC, which is where the life's arithmetic is done, so that a time zone never moves a day.
    fileprivate var utcDate: Date { Self.utcCalendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0) }
}

/// One dot of the life: a stretch of about five years, and how much of it is behind the day.
nonisolated struct TimelineLifeMarker: Equatable, Sendable {
    let startYear: Int
    let endYear: Int
    /// 0 for a stretch that has not begun, to 1 for one that is over.
    let progress: Double

    var isComplete: Bool { progress >= 1 }
    var isCurrent: Bool { progress > 0 && progress < 1 }
    /// `2026` or `2026-2031`, which a dot is read out as.
    var label: String { startYear == endYear ? String(startYear) : "\(startYear)-\(endYear)" }
}

nonisolated enum TimelineLife {
    /// About how many years each dot stands for.
    static let preferredYearsPerMarker = 5.0

    /// The life from `birthday` to `endingAge`, in stretches of about five years that all have the same length, with how far `day` is through each.
    /// None where there is no birthday or the age is no use.
    static func markers(birthday: CalendarDay?, endingAge: Int, on day: CalendarDay) -> [TimelineLifeMarker] {
        guard let birthday, endingAge > 0 else { return [] }
        let count = max(1, Int((Double(endingAge) / preferredYearsPerMarker).rounded()))
        let years = Double(endingAge) / Double(count)
        let born = birthday.utcDate, today = day.utcDate
        let calendar = CalendarDay.utcCalendar
        return (0..<count).map { index in
            let start = adding(years: Double(index) * years, to: born)
            let end = adding(years: min(Double(endingAge), Double(index + 1) * years), to: born)
            let progress = progress(of: today, from: start, to: end)
            return TimelineLifeMarker(startYear: calendar.component(.year, from: start), endYear: calendar.component(.year, from: end), progress: progress)
        }
    }

    /// `date` and so many years on, which may be part of one (between this year's day and the next year's, in proportion). A 29 February is the 28th in a year without.
    private static func adding(years: Double, to date: Date) -> Date {
        guard years > 0 else { return date }
        let whole = Int(years.rounded(.down)), part = years - Double(whole)
        let start = adding(wholeYears: whole, to: date)
        guard part > Double.ulpOfOne else { return start }
        let next = adding(wholeYears: whole + 1, to: date)
        return Date(timeIntervalSince1970: start.timeIntervalSince1970 + (next.timeIntervalSince1970 - start.timeIntervalSince1970) * part)
    }

    private static func adding(wholeYears years: Int, to date: Date) -> Date {
        let calendar = CalendarDay.utcCalendar
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let year = c.year! + years
        let lastDay = calendar.range(of: .day, in: .month, for: calendar.date(from: DateComponents(year: year, month: c.month!, day: 1))!)!.count
        return calendar.date(from: DateComponents(year: year, month: c.month!, day: min(c.day!, lastDay)))!
    }

    private static func progress(of today: Date, from start: Date, to end: Date) -> Double {
        let total = end.timeIntervalSince(start), elapsed = today.timeIntervalSince(start)
        if total <= 0 { return today >= end ? 1 : 0 }
        return min(1, max(0, elapsed / total))
    }
}
