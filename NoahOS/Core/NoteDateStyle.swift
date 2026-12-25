import Foundation

nonisolated extension Date.FormatStyle {
    /// A date as a note shows it: "Dec 21, 2026". The note rows of both apps, the planner's rows and the properties box (with the time after it where the property has one) say it
    /// this way; Timeline's month and day headings are longer on purpose.
    static var noteDay: Date.FormatStyle { Date.FormatStyle().month(.abbreviated).day().year() }
}
