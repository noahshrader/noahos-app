import Foundation

/// One window of the habits' bars: what was done of what could be, summed over the habits, and each habit's share of the bar.
nonisolated struct HabitWindow: Equatable, Sendable, Identifiable {
    struct Segment: Equatable, Sendable, Identifiable {
        let name: String
        let completed: Int
        let possible: Int
        /// How much of the whole bar it fills, 0 to 1: its days done out of every habit's possible days.
        let share: Double
        var id: String { name }
        var percent: Int { HabitWindow.percent(completed, of: possible) }
    }

    let label: String
    let completed: Int
    let possible: Int
    let segments: [Segment]
    var id: String { label }
    var percent: Int { Self.percent(completed, of: possible) }

    static func percent(_ done: Int, of possible: Int) -> Int {
        possible > 0 ? min(max(Int((Double(done) / Double(possible) * 100).rounded()), 0), 100) : 0
    }
}

nonisolated extension GoalsDashboard {
    /// The habits the goals check counts, in the order they are shown.
    static let habitNames = ["Diet", "Exercise", "Reading", "Sleep"]

    /// The week that was reviewed, the month (the four weeks to its end, as the check counts it) and the year, each as a bar.
    var habitWindows: [HabitWindow] {
        let habits = Self.habitNames.compactMap { name in self.habits?.first { $0.name == name } }
        func window(_ label: String, _ done: KeyPath<Habit, Int>, _ possible: KeyPath<Habit, Int>) -> HabitWindow {
            let total = habits.reduce(0) { $0 + $1[keyPath: possible] }
            return HabitWindow(
                label: label, completed: habits.reduce(0) { $0 + $1[keyPath: done] }, possible: total,
                segments: habits.map { HabitWindow.Segment(name: $0.name, completed: $0[keyPath: done], possible: $0[keyPath: possible],
                                                           share: total > 0 ? Double($0[keyPath: done]) / Double(total) : 0) })
        }
        return [window("Past week", \.completedCurrentWeek, \.possibleCurrentWeek),
                window("Month", \.completedMonthToDate, \.possibleMonthToDate),
                window("Year", \.completedYearToDate, \.possibleYearToDate)]
    }
}
