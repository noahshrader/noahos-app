import Foundation

nonisolated extension Date.FormatStyle {
    /// A date as a note shows it: "Dec 21, 2026". The Mac's note rows and the properties box (on both apps, with the time after it where the property has one)
    /// say it this way. The iPhone's rows add the time on purpose (`AUDIT-PLAN.md` I5), and Timeline's month and day headings are longer on purpose.
    static var noteDay: Date.FormatStyle { Date.FormatStyle().month(.abbreviated).day().year() }
}
