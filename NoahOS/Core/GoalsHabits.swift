import Foundation

/// What was done of what could be: days a habit was checked out of the days with a record of it. A day with no record is not among the days that could be done, so it is never counted as missed.
nonisolated struct HabitCount: Decodable, Equatable, Sendable {
    var completed = 0
    var possible = 0

    /// 0 to 1; nil where nothing could be done.
    var rate: Double? { possible > 0 ? Double(completed) / Double(possible) : nil }
}

nonisolated extension GoalsDashboard {
    /// The habits the goals check counts, in the order they are shown.
    static let habitNames = ["Diet", "Exercise", "Reading", "Sleep"]
    /// A week's share where the check did not count it habit by habit.
    static let allHabits = "All habits"

    /// A rate (0 to 1) as a whole percentage, 0 to 100.
    static func percent(_ rate: Double) -> Int { min(max(Int((rate * 100).rounded()), 0), 100) }

    /// One habit's totals over the check's windows: the week reviewed and the year so far, which Home falls back on where the check wrote no weekly history.
    struct Habit: Decodable, Equatable, Sendable {
        let name: String
        var completedCurrentWeek = 0, possibleCurrentWeek = 0
        var completedYearToDate = 0, possibleYearToDate = 0

        private enum CodingKeys: String, CodingKey { case name, completedCurrentWeek, possibleCurrentWeek, completedYearToDate, possibleYearToDate }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            completedCurrentWeek = try c.decodeIfPresent(Int.self, forKey: .completedCurrentWeek) ?? 0
            possibleCurrentWeek = try c.decodeIfPresent(Int.self, forKey: .possibleCurrentWeek) ?? 0
            completedYearToDate = try c.decodeIfPresent(Int.self, forKey: .completedYearToDate) ?? 0
            possibleYearToDate = try c.decodeIfPresent(Int.self, forKey: .possibleYearToDate) ?? 0
        }
    }

    /// The habits week by week: up to eight completed weeks that do not overlap, each summed over the habits, and the year's rate, as the check counted them.
    struct HabitTrend: Decodable, Equatable, Sendable {
        var weeks: [HabitWeek]?
        var yearToDateRate: Double?
    }

    /// What days the check had habit records for.
    struct HabitCoverage: Decodable, Equatable, Sendable {
        var currentWeekHabitDays: Int?
    }

    /// One week of the trend: what was done of what could be over the four habits, and each habit's own count.
    struct HabitWeek: Decodable, Equatable, Sendable, Identifiable {
        let periodStart: String
        let periodEnd: String
        var completed = 0
        var possible = 0
        var rate: Double?
        var byHabit: [String: HabitCount]?
        var id: String { periodStart }

        /// The rate the check wrote, or, where it wrote none, the one its counts give.
        var consistency: Double? { rate ?? HabitCount(completed: completed, possible: possible).rate }

        /// What each habit added to the week's rate, in `habitNames`' order: its days done out of every habit's possible days, so the shares add up to the rate. A week the check
        /// counted by habit has one for each habit it counted; one it did not is one share, `allHabits`, the whole rate.
        var shares: [(habit: String, share: Double)] {
            guard let byHabit, possible > 0 else { return consistency.map { [(GoalsDashboard.allHabits, $0)] } ?? [] }
            return GoalsDashboard.habitNames.compactMap { name in byHabit[name].map { (name, Double($0.completed) / Double(possible)) } }
        }
    }

    /// A habit and its count over a stretch of days.
    struct HabitTally: Equatable, Sendable, Identifiable {
        let name: String
        let count: HabitCount
        var id: String { name }
    }

    /// The trend's weeks in the order they ran, the last eight, each with a rate to plot.
    var habitWeeks: [HabitWeek] {
        Array((habitTrend?.weeks ?? []).filter { $0.consistency != nil }.sorted { $0.periodStart < $1.periodStart }.suffix(8))
    }

    /// The year so far: the rate the check wrote, or the one its yearly totals give; nil where it has neither.
    var habitYearToDateRate: Double? {
        habitTrend?.yearToDateRate ?? HabitCount(completed: knownHabits.reduce(0) { $0 + $1.completedYearToDate },
                                                 possible: knownHabits.reduce(0) { $0 + $1.possibleYearToDate }).rate
    }

    /// The latest week that was reviewed, habit by habit, in `habitNames`' order: the trend's last week, or, where it has none with a count for each habit, the week the check's
    /// totals cover. Empty where neither has a count.
    var latestHabits: [HabitTally] {
        if let byHabit = habitWeeks.last?.byHabit {
            let tallies = Self.habitNames.compactMap { name in byHabit[name].map { HabitTally(name: name, count: $0) } }
            if !tallies.isEmpty { return tallies }
        }
        let tallies = knownHabits.map { HabitTally(name: $0.name, count: HabitCount(completed: $0.completedCurrentWeek, possible: $0.possibleCurrentWeek)) }
        return tallies.contains { $0.count.possible > 0 } ? tallies : []
    }

    /// Every habit's days together: what was done of what could be, over the tallies.
    static func total(of tallies: [HabitTally]) -> HabitCount {
        HabitCount(completed: tallies.reduce(0) { $0 + $1.count.completed }, possible: tallies.reduce(0) { $0 + $1.count.possible })
    }

    /// The check's habit totals for the habits it counts, in their order.
    private var knownHabits: [Habit] { Self.habitNames.compactMap { name in habits?.first { $0.name == name } } }
}
