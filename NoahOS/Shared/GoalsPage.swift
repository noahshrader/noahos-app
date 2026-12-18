import SwiftUI

/// What the Goals view says, section after section, on every screen it is shown on: how the year is going, how last week went, the
/// habits and the areas of improvement, all read from the weekly check's progress note. Nothing here is written: the check is run
/// outside the app, and the page follows its note. The host puts it in a scroll view, and (on the Mac) tabs that lead to its sections.
struct GoalsPage: View {
    let content: GoalsContent
    /// The note the weekly check writes its results to, for what the page says without one.
    let progressNote: String
    /// Whether the headings are set as the Feed sets its own (the phone), the year said by the host's title and not by a line of its own.
    /// Without, they are the sidebar's headings with a rule running out to their right (the Mac).
    var feedStyle = false

    /// The title a host puts over the page: the year the plan is for, else just "Goals".
    static func title(of content: GoalsContent) -> String {
        if case .ready(let dashboard, _) = content, let year = dashboard.developmentPlan?.year { return "\(String(year)) Goals" }
        return RightSidebarTab.goals.title
    }

    @Environment(\.typography) private var typography

    var body: some View {
        LazyVStack(alignment: .leading, spacing: feedStyle ? 0 : 28) {
            switch content {
            case .missing:
                SidebarNotice(title: "No goals check yet", text: "The weekly goals check writes its results to “\(progressNote)”. They show here once it has run.")
            case .unreadable(let problem):
                SidebarNotice(title: "The goals check cannot be read", text: "\(problem) It is in “\(progressNote)”.")
            case .ready(let dashboard, let areas):
                OverviewSection(dashboard: dashboard, feedStyle: feedStyle).id(GoalsSection.overview)
                LastWeekSection(dashboard: dashboard, feedStyle: feedStyle).padding(.top, sectionRoom).id(GoalsSection.lastWeek)
                HabitsSection(dashboard: dashboard, feedStyle: feedStyle).padding(.top, sectionRoom).id(GoalsSection.habits)
                if AreasSection.hasContent(dashboard, areas) { AreasSection(dashboard: dashboard, areas: areas, feedStyle: feedStyle).padding(.top, sectionRoom).id(GoalsSection.areas) }
                SourceDetails(dashboard: dashboard).padding(.top, feedStyle ? typography.gap(from: .text, to: .other) : 28)
            }
        }
        .scrollTargetLayout()
    }

    /// The room above a section but the first, where a heading has the room above it that the Feed gives its own (the sidebar's
    /// sections are spaced by the stack).
    private var sectionRoom: CGFloat { feedStyle ? typography.gap(from: .other, to: .heading(feedSectionLevel)) : 0 }
}

/// The sections of the Goals view, which its tabs lead to and follow as it scrolls.
enum GoalsSection: CaseIterable {
    case overview, lastWeek, habits, areas

    var title: String {
        switch self {
        case .overview: "Overview"
        case .lastWeek: "Last Week"
        case .habits: "Habits"
        case .areas: "Areas"
        }
    }
}

/// How the year is going against the plan: its summary, and what is aligned with it and what is drifting.
private struct OverviewSection: View {
    let dashboard: GoalsDashboard
    var feedStyle = false
    @Environment(\.typography) private var typography

    var body: some View {
        GoalsBlock(feedStyle: feedStyle, spacing: 10, feedSpacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                if !feedStyle, let year = dashboard.developmentPlan?.year {   // the phone's title says it
                    Text("\(String(year)) Goals").font(typography.font(.listDetail)).foregroundStyle(.secondary)
                }
                GoalsHeading(title: "Overview", feedStyle: feedStyle)
            }
        } content: {
            GoalsParagraph(text: dashboard.yearRead?.summary, empty: "No summary of the year yet.")
            SignalLists(signals: dashboard.yearRead?.signals ?? [], feedStyle: feedStyle)
        }
    }
}

/// The year's signals under the two words they start with, in the order they are written.
private struct SignalLists: View {
    let signals: [String]
    let feedStyle: Bool
    @Environment(\.typography) private var typography

    var body: some View {
        let groups = GoalsSignals.groups(signals)
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: feedStyle ? 0 : 6) {
                if let label = group.label { GoalsSubheading(title: label, feedStyle: feedStyle) }
                GoalsBullets(items: group.items)
            }
            .padding(.top, feedStyle && group.label == nil ? typography.gap(from: .item, to: .text) : 0)   // a list of its own
        }
    }
}

/// How last week went: how it stands, in a sentence or two, and what was won, what was tense and what was learned.
private struct LastWeekSection: View {
    let dashboard: GoalsDashboard
    var feedStyle = false
    @Environment(\.typography) private var typography

    var body: some View {
        GoalsBlock(feedStyle: feedStyle, spacing: 10, feedSpacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GoalsHeading(title: "Last Week", feedStyle: feedStyle)
                if let status = dashboard.weekStatus { StatusPill(status: status) }
            }
        } content: {
            GoalsParagraph(text: dashboard.weeklyAssessment?.summary, empty: "No summary of the week yet.")
            ForEach([("Wins", dashboard.wins), ("Tensions", dashboard.tensions), ("Learnings", dashboard.learnings)], id: \.0) { title, items in
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: feedStyle ? 0 : 6) {
                        GoalsSubheading(title: title, feedStyle: feedStyle)
                        GoalsBullets(items: items)
                    }
                    .card(if: !feedStyle)
                }
            }
        }
    }
}

/// The four habits as bars: the past week, the month and the year, each one bar of what was done of what could be, split by habit.
private struct HabitsSection: View {
    let dashboard: GoalsDashboard
    var feedStyle = false
    @Environment(\.typography) private var typography

    var body: some View {
        GoalsBlock(feedStyle: feedStyle, spacing: 10, feedSpacing: 10) {
            GoalsHeading(title: "Habits", feedStyle: feedStyle)
        } content: {
            let windows = dashboard.habitWindows
            if windows.allSatisfy({ $0.possible == 0 }) {
                GoalsParagraph(text: nil, empty: "No habit data yet.")
            } else {
                HStack(spacing: 12) {
                    ForEach(windows[0].segments) { habit in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(HabitColor.color(of: habit.name)).frame(width: 9, height: 9)
                            Text(habit.name).font(typography.font(.listDetail))
                        }
                    }
                }
                ForEach(windows) { HabitBar(window: $0) }
            }
        }
    }
}

/// One window's bar: its name, the bar with a segment for each habit, and what share of all habit days were done.
private struct HabitBar: View {
    let window: HabitWindow
    @Environment(\.typography) private var typography

    var body: some View {
        HStack(spacing: 10) {
            Text(window.label).font(typography.font(.listDetail)).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08))
                    HStack(spacing: 0) {
                        ForEach(window.segments) { segment in
                            Rectangle().fill(HabitColor.color(of: segment.name))
                                .frame(width: proxy.size.width * segment.share)
                                .help("\(segment.name): \(segment.completed) of \(segment.possible) (\(segment.percent)%)")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            .frame(height: 18)
            Text("\(window.percent)%").font(typography.font(.listDetail)).monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
        }
        .help("\(window.label): \(window.completed) of \(window.possible) habit days (\(window.percent)%)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(window.label): \(window.percent) percent, \(window.completed) of \(window.possible) habit days")
    }
}

/// The colour of each habit's part of the bars.
private enum HabitColor {
    static func color(of habit: String) -> Color {
        switch habit {
        case "Diet": .green
        case "Exercise": .purple
        case "Reading": .blue
        default: .yellow   // Sleep
        }
    }
}

/// Where each area of improvement stands: the plan's ranking as a chart, and a card for each area the check read.
struct AreasSection: View {
    let dashboard: GoalsDashboard
    let areas: [GoalsDashboard.Area]
    var feedStyle = false
    @Environment(\.typography) private var typography

    /// Whether there is a chart or a card to show.
    static func hasContent(_ dashboard: GoalsDashboard, _ areas: [GoalsDashboard.Area]) -> Bool {
        areas.count >= PriorityChart.minimumAreas || dashboard.categoryAlignmentCards?.isEmpty == false
    }

    var body: some View {
        GoalsBlock(feedStyle: feedStyle, spacing: 12, feedSpacing: 12) {
            GoalsHeading(title: "Areas of Improvement", feedStyle: feedStyle)
        } content: {
            if areas.count >= PriorityChart.minimumAreas {
                PriorityChart(areas: areas).frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(areas) { area in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(area.placement)").monospacedDigit().foregroundStyle(.secondary).frame(width: 16, alignment: .trailing)
                            Text(area.area)
                        }
                    }
                }
                .font(typography.font(.listDetail))
            }
            ForEach(dashboard.categoryAlignmentCards ?? []) { card in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(card.title).font(typography.font(.listTitle)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let status = card.status.flatMap(GoalsStatus.init(rawValue:)) { StatusPill(status: status) }
                    }
                    Text(card.signal ?? "No strong signal this week.").font(typography.font(.listDetail)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .sidebarCard()
            }
        }
    }
}

/// When the check was made, and what it covered.
private struct SourceDetails: View {
    let dashboard: GoalsDashboard
    @Environment(\.typography) private var typography

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows, id: \.0) { label, value in
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(value).multilineTextAlignment(.trailing)
                }
            }
        }
        .font(typography.font(.listDetail))
    }

    private var rows: [(String, String)] {
        var rows = [("Last updated", GoalsDates.timestamp(dashboard.generatedAt)), ("Review window", GoalsDates.range(dashboard.periodStart, dashboard.periodEnd))]
        if let days = dashboard.journalCoverage, let reviewed = days.yearToDateReviewedDays, let possible = days.yearToDatePossibleDays {
            rows.append(("Notes reviewed this year", "\(reviewed) of \(possible) days"))
        }
        if let plan = dashboard.sourceStatus?.developmentPlanPath { rows.append(("Development plan", plan)) }
        return rows
    }
}

// MARK: Pieces

/// The levels of the Feed's own headings: "Main Themes" and the rest are `####` in a summary note, and what is under one of them (a
/// framework in "Frameworks and Models") is `#####`. The phone's Goals page sets its sections and its labels at the same two.
private let feedSectionLevel = 4
private let feedLabelLevel = 5

/// A section: its heading over what it holds. The sidebar spaces them with the rest of its lines, but in the Feed's style no room
/// separates a heading from what follows it but its own room below (`Typography.gap`), which the heading carries, so the body is spaced
/// on its own.
private struct GoalsBlock<Heading: View, Content: View>: View {
    let feedStyle: Bool
    /// The room between the lines of a section in the sidebar, and between the parts of a body in the Feed's style.
    let spacing: CGFloat
    let feedSpacing: CGFloat
    @ViewBuilder let heading: Heading
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: feedStyle ? 0 : spacing) {
            heading
            if feedStyle {
                VStack(alignment: .leading, spacing: feedSpacing) { content }
            } else {
                content
            }
        }
    }
}

/// A section's heading: the sidebar's, with a rule running out to its right, or one set as the Feed sets the headings of a note.
private struct GoalsHeading: View {
    let title: String
    let feedStyle: Bool
    @Environment(\.typography) private var typography

    var body: some View {
        if feedStyle {
            Text(title).font(typography.font(.heading(feedSectionLevel))).fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, typography.spaceAfter(heading: feedSectionLevel)).accessibilityAddTraits(.isHeader)
        } else {
            SidebarHeading(title: title)
        }
    }
}

/// A label inside a section: a heading as the Feed has its headings on the phone, else the small grey line of the Mac's sidebar.
private struct GoalsSubheading: View {
    let title: String
    let feedStyle: Bool
    @Environment(\.typography) private var typography

    var body: some View {
        if feedStyle {
            Text(title).font(typography.font(.heading(feedLabelLevel))).fixedSize(horizontal: false, vertical: true)
                .padding(.top, typography.gap(from: .item, to: .heading(feedLabelLevel))).padding(.bottom, typography.spaceAfter(heading: feedLabelLevel))
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(title).font(typography.font(.listTitle)).foregroundStyle(.secondary)
        }
    }
}

private extension View {
    @ViewBuilder func card(if on: Bool) -> some View {
        if on { sidebarCard() } else { self }
    }
}

private struct GoalsParagraph: View {
    let text: String?
    let empty: String

    var body: some View {
        if let text, !text.isEmpty {
            Text(text).noteText()
        } else {
            Text(empty).noteText().italic().foregroundStyle(.tertiary)
        }
    }
}

private struct GoalsBullets: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                SidebarListItem { Text(verbatim: item).noteText() }
            }
        }
    }
}

/// A status as a pill: green where it is good, orange where it is not.
private struct StatusPill: View {
    let status: GoalsStatus
    @Environment(\.typography) private var typography

    var body: some View {
        let color = status.isGood ? Color.green : Color.orange
        Text(status.title)
            .font(typography.font(.listDetail).weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .fixedSize()
    }
}
