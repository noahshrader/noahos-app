import Foundation

/// The dates the goals check writes (`2026-12-07`) as Home shows them.
nonisolated enum GoalsDates {
    /// The day a date the check writes is (at midnight, in the Gregorian calendar); nil for one that is not a day.
    static func day(_ iso: String) -> Date? { CalendarDay(key: iso)?.date(in: Calendar(identifier: .gregorian)) }

    /// `Dec 7 – Dec 13`; a day that is not one is shown as it was written.
    static func range(_ start: String, _ end: String, locale: Locale = .current) -> String {
        func short(_ iso: String) -> String { day(iso).map { $0.formatted(Date.FormatStyle(locale: locale).month(.abbreviated).day()) } ?? iso }
        return "\(short(start)) – \(short(end))"
    }
}
