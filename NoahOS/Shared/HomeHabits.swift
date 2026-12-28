import Charts
import SwiftUI

/// The habits' consistency, in the grey panel: the year so far under the title, a stacked bar of the weekly rate, habit by habit, for each of the trend's weeks (up to eight, in the order they ran, with the year's rate as a dashed
/// line). Only the weeks the check counted are drawn; the week, four weeks and year totals are not points of it. The latest week's habits are in Last Week's Review (`WeekHabits`).
struct HomeHabitConsistencySection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        let weeks = dashboard.habitWeeks, yearToDate = dashboard.habitYearToDateRate
        HomeSection(title: "Habit Consistency", detail: yearToDate.map { "\(GoalsDashboard.percent($0))% year to date" }) {
            if weeks.isEmpty {
                HomeEmptyText("No habit data yet.")
            } else if weeks.count >= 2 {
                HabitTrendChart(weeks: weeks, yearToDate: yearToDate)
            } else {
                HomeEmptyText("Not enough weekly history for a trend yet.")
            }
        }
    }
}

/// The weekly rate as a stacked bar a week, each habit's part of it in the habit's colour (`HabitColor`) (its days done out of every habit's possible days, so the bar is as tall as the week's
/// rate), on a scale of 0 to 100%, the weeks named by the day they start; the year's rate as a dashed rule, and the habits' colours in a legend under it.
private struct HabitTrendChart: View {
    let weeks: [GoalsDashboard.HabitWeek]
    let yearToDate: Double?

    var body: some View {
        let bars = weeks.map { week in (week: week, label: GoalsDates.day(week.periodStart).map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? week.periodStart) }
        let habits = GoalsDashboard.habitNames + (weeks.contains { $0.byHabit == nil } ? [GoalsDashboard.allHabits] : [])
        Chart {
            ForEach(bars, id: \.week.id) { bar in
                ForEach(bar.week.shares, id: \.habit) { part in
                    BarMark(x: .value("Week", bar.label), y: .value("Consistency", part.share * 100), width: .ratio(0.55))
                        .foregroundStyle(by: .value("Habit", part.habit))
                        .accessibilityLabel("Week of \(GoalsDates.range(bar.week.periodStart, bar.week.periodEnd)), \(part.habit)")
                        .accessibilityValue("\(GoalsDashboard.percent(part.share)) percent of the week’s habit days")
                }
            }
            if let yearToDate {
                RuleMark(y: .value("Year to date", GoalsDashboard.percent(yearToDate)))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .trailing, spacing: 2) {
                        Text("Year to date").font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Year to date")
                    .accessibilityValue("\(GoalsDashboard.percent(yearToDate)) percent")
            }
        }
        .chartForegroundStyleScale(domain: habits, range: habits.map(HabitColor.color(of:)))
        .chartLegend(position: .bottom, alignment: .leading)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                AxisGridLine().foregroundStyle(SectionCard.outline)
                AxisValueLabel { if let percent = value.as(Int.self) { Text("\(percent)%") } }
            }
        }
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel(collisionResolution: .greedy) }
        }
        .frame(height: 200)
        .accessibilityLabel("Weekly habit consistency, by habit")
    }
}

/// The habits in the latest week reviewed, at the foot of Last Week's Review: its heading with the share of every habit's days that were done at the right, one bar across with each
/// habit's days done in its colour (each its days out of every habit's possible days, so the filled part is the week's share), and each habit's count under it (`Diet 2/6`), with no text
/// under them. A day with no record is not among the days that could be done, so it is never a miss.
struct WeekHabits: View {
    /// The latest week's habits, in their order (`GoalsDashboard.latestHabits`).
    let habits: [GoalsDashboard.HabitTally]

    var body: some View {
        let total = GoalsDashboard.total(of: habits)
        VStack(alignment: .leading, spacing: 10) {
            HomeTitleRow(detail: total.rate.map { "\(GoalsDashboard.percent($0))% of habit days" }) {
                Label { Text("Habits").homeCardTitle() } icon: { Image(systemName: "checklist").foregroundStyle(Color.accentColor) }
            }
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(habits) { habit in
                        Rectangle().fill(HabitColor.color(of: habit.name))
                            .frame(width: total.possible > 0 ? proxy.size.width * Double(habit.count.completed) / Double(total.possible) : 0)
                    }
                    Spacer(minLength: 0)
                }
                .background(Color.primary.opacity(Palette.Fill.soft))
                .clipShape(RoundedRectangle(radius: Radius.bar))
            }
            .frame(height: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Habits last week")
            .accessibilityValue("\(total.completed) of \(total.possible) habit days: " + habits.map { "\($0.name) \($0.count.completed) of \($0.count.possible)" }.joined(separator: ", "))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(habits) { habit in
                    HStack(spacing: 6) {
                        Circle().fill(HabitColor.color(of: habit.name)).frame(width: 8, height: 8)
                        Text("\(habit.name) \(habit.count.completed)/\(habit.count.possible)").noteText(.listDetail).monospacedDigit()
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Each habit's colour, the same in the chart, its legend and the latest week's bar (`WeekHabits`): distinct hues, so the habits tell apart in a stacked bar; grey for a week not counted by habit.
enum HabitColor {
    static func color(of habit: String) -> Color {
        switch habit {
        case "Diet": .green
        case "Exercise": .orange
        case "Reading": .blue
        case "Sleep": .purple
        default: .gray
        }
    }
}
