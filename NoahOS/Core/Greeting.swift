import Foundation

/// What Home says at the top: a greeting for the time of day, to the person the app is for.
enum Greeting {
    /// Who the app is for. It has no accounts, and nothing on either device holds a first name to read instead.
    static let name = "Noah"

    /// "Good morning, Noah" until noon, "Good afternoon, Noah" until six, then "Good evening, Noah" (the small hours too, which are the
    /// evening that has not ended yet).
    static func text(at date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let part = switch hour {
        case 5..<12: "morning"
        case 12..<18: "afternoon"
        default: "evening"
        }
        return "Good \(part), \(name)"
    }

    /// The system's own symbol for a calendar page showing the day of the month ("28.calendar" on the 28th), for the button that opens the day's note.
    static func calendarSymbol(at date: Date, calendar: Calendar = .current) -> String { "\(calendar.component(.day, from: date)).calendar" }

    /// The day under the greeting, with the weekday and the month in full ("Sunday, December 27"), in the person's language and order.
    static func dateText(at date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        style = style.weekday(.wide).month(.wide).day()
        return date.formatted(style)
    }
}
