import Charts
import SwiftUI

/// The habits' consistency, under a heading (`HomeHeading`) with the year so far at the right of its line, in no card of its own: a stacked bar of the weekly rate, habit by habit, for each of the trend's weeks (up to eight, in the order they ran, with the year's rate as a dashed
/// line). Only the weeks the check counted are drawn; the week, four weeks and year totals are not points of it. The latest week's habits are in Last Week (`WeekHabits`).
struct HomeHabitConsistencySection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        let weeks = dashboard.habitWeeks, yearToDate = dashboard.habitYearToDateRate
        VStack(alignment: .leading, spacing: 16) {
            HomeHeading(title: "Habit Consistency", detail: yearToDate.map { "\(GoalsDashboard.percent($0))% YTD" })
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
/// rate), on a scale of 0 to 100%, the weeks named by the day they start; the year's rate as a dashed rule, and the habits' colours in the legend under it (`HabitLegend`, as under the week's bar).
private struct HabitTrendChart: View {
    let weeks: [GoalsDashboard.HabitWeek]
    let yearToDate: Double?
    @Environment(\.typography) private var typography

    var body: some View {
        let bars = weeks.map { week in (week: week, label: GoalsDates.day(week.periodStart).map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? week.periodStart) }
        let habits = GoalsDashboard.habitNames + (weeks.contains { $0.byHabit == nil } ? [GoalsDashboard.allHabits] : [])
        VStack(alignment: .leading, spacing: 10) {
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
                            Text("YTD").themedFont(.caption2).foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("Year to date")
                        .accessibilityValue("\(GoalsDashboard.percent(yearToDate)) percent")
                }
            }
            .chartForegroundStyleScale(domain: habits, range: habits.map { HabitColor.color(of: $0, accent: typography.accent) })
            .chartLegend(.hidden)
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
            .padding(.top, 8)      // the top axis label is drawn at the chart's edge, so this puts it as far under the title as the other sections' first content is
            .accessibilityLabel("Weekly habit consistency, by habit")
            HabitLegend(entries: habits.map { (name: $0, count: nil) })
        }
    }
}

/// The habits in the latest week reviewed, at the top of Last Week: its heading with the days the check had a record for at the right (`2 days recorded`, left out where it did not say), one bar across with each
/// habit's days done in its colour (each its days out of every habit's possible days, so the filled part is the week's share), and, over it, each habit's key with its count under the name (`2/6`), with
/// no text under the bar. A day with no record is not among the days that could be done, so it is never a miss.
struct WeekHabits: View {
    /// The latest week's habits, in their order (`GoalsDashboard.latestHabits`).
    let habits: [GoalsDashboard.HabitTally]
    /// The days of the week that had a habit record (`GoalsDashboard.daysRecorded`); the others are not misses.
    let daysRecorded: Int?
    @Environment(\.typography) private var typography

    var body: some View {
        let total = GoalsDashboard.total(of: habits)
        VStack(alignment: .leading, spacing: 10) {
            HomeTitleRow(detail: daysRecorded.map { $0 == 1 ? "1 day recorded" : "\($0) days recorded" }) {
                HomeCardLabel("Habits", symbol: "checklist")
            }
            HabitLegend(entries: habits.map { (name: $0.name, count: "\($0.count.completed)/\($0.count.possible)") })      // over the bar: each habit and its count
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(habits) { habit in
                        Rectangle().fill(HabitColor.color(of: habit.name, accent: typography.accent))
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
        }
    }
}

/// The habits' key, one for the latest week's bar and for the consistency chart, so that they match: a dot in the habit's colour and its name for each (`listDetail`) and, where there is a count (the
/// week's bar), the count under the name as a headline is set (`homeHeadline`: the body's size, semibold), so the week's numbers read as a row of headings. On one line where they fit the width, otherwise in a grid that fills
/// it. Read out by the chart or bar it sits with.
struct HabitLegend: View {
    let entries: [(name: String, count: String?)]
    @Environment(\.typography) private var typography
    /// The room between one habit's key and the next, and between a dot and its name.
    private static let itemGap: CGFloat = 28
    private static let dotGap: CGFloat = 4

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Self.itemGap) { items }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 10) { items }
        }
        .accessibilityHidden(true)
    }

    private var items: some View {
        ForEach(entries, id: \.name) { entry in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Self.dotGap) {
                    Circle().fill(HabitColor.color(of: entry.name, accent: typography.accent)).frame(width: 8, height: 8)
                    Text(entry.name).noteText(.listDetail).lineLimit(1)
                }
                if let count = entry.count { Text(count).homeHeadline().monospacedDigit() }
            }
            .fixedSize()
        }
    }
}

/// Each habit's colour, the same in the chart, its legend and the latest week's bar (`WeekHabits`): distinct hues, so the habits tell apart in a stacked bar; grey for a week not counted by habit.
/// In the Noah Shrader theme they are the brand's other colours, the accent chosen left out (`AccentChoice.companions`); in the default theme, the system's.
enum HabitColor {
    static func color(of habit: String, accent: AccentChoice?) -> Color {
        switch habit {
        case "Diet": AccentTheme.companion(0, to: accent, fallback: .green)
        case "Exercise": AccentTheme.companion(1, to: accent, fallback: .orange)
        case "Reading": AccentTheme.companion(2, to: accent, fallback: .blue)
        case "Sleep": AccentTheme.companion(3, to: accent, fallback: .purple)
        default: .gray
        }
    }
}
