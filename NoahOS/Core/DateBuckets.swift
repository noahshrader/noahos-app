import Foundation

/// Apple Notes style section titles for a note list sorted by date.
nonisolated enum DateBuckets {
    static func title(for date: Date, now: Date = Date(), calendar cal: Calendar = .current) -> String {
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "Today" }   // includes dates slightly in the future (clock skew, sync)
        if days == 1 { return "Yesterday" }
        if days > 1 && days < 7 { return "Previous 7 Days" }
        if days >= 7 && days < 30 { return "Previous 30 Days" }
        if cal.component(.year, from: date) == cal.component(.year, from: now) { return date.formatted(.dateTime.month(.wide)) }
        return date.formatted(.dateTime.month(.wide).year())
    }
}
