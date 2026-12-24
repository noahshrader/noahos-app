import SwiftUI

/// What Progress says, section after section, on every screen it is shown on: how the year is going, how last week went, the
/// habits and the areas of improvement, all read from the weekly check's progress note. Nothing here is written: the check is run
/// outside the app, and the page follows its note. The host puts it in a scroll view (it has no
/// title). Its headings are set as the Feed sets those of a note (`Typography.gap`).
struct GoalsPage: View {
    /// What of the page is shown: all of it, or this week's focus alone, or all but it (the phone shows them in sheets of their own).
    enum Part: Identifiable { case all, focus, rest; var id: Self { self } }

    /// The heading of this week's focus, wherever it is named.
    static let focusTitle = "This Week’s Focus"
    /// What its section is called on a page of its own (`Part.focus`), which the host has titled `focusTitle`.
    fileprivate static let focusSectionTitle = "Focus"

    let content: GoalsContent
    /// The note the weekly check writes its results to, for what the page says without one.
    let progressNote: String
    var part = Part.all

    @Environment(\.typography) private var typography
    @Environment(\.pageSectionStyle) private var sectionStyle

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            switch content {
            case .loading:
                EmptyView()      // for the moment it takes to read the note: nothing, not that there is none
            case .missing:
                SidebarNotice(title: "No goals check yet", text: "The weekly goals check writes its results to “\(progressNote)”. They show here once it has run.")
            case .unreadable(let problem):
                SidebarNotice(title: "The goals check cannot be read", text: "\(problem) It is in “\(progressNote)”.")
            case .ready(let dashboard, let areas):
                if part != .rest { FocusSection(dashboard: dashboard, alone: part == .focus) }
                if part != .focus {
                    OverviewSection(dashboard: dashboard).padding(.top, part == .all ? sectionRoom : 0)
                    LastWeekSection(dashboard: dashboard).padding(.top, sectionRoom)
                    HabitsSection(dashboard: dashboard).padding(.top, sectionRoom)
                    if AreasSection.hasContent(dashboard, areas) { AreasSection(dashboard: dashboard, areas: areas).padding(.top, sectionRoom) }
                    SourceDetails(dashboard: dashboard).padding(.top, sectionStyle == nil ? typography.gap(from: .text, to: .other) : SectionCard.gap)      // as far from the last card as the sections are from each other
                        .padding(.horizontal, sectionStyle?.inset ?? 0)       // in line with what is in the sections
                }
            }
        }
    }

    /// The room above a section but the first: the room above a heading that the Feed gives its own (a host that sets the sections its own
    /// way gives them theirs, `PageSectionStyle.sectionGap`).
    private var sectionRoom: CGFloat { sectionStyle?.sectionGap ?? typography.gap(from: .other, to: .heading(FeedMarkdown.sectionLevel)) }
}

/// This week's focus, above the rest, in a panel tinted with the accent colour under a heading of its own: what the weekly check says to focus on, each as its title over its action, which says why
/// and what to do, with a line between one and the next (the focus's `reason` and `relatedArea` are in the note, and not shown).
///
/// On a page of its own (`alone`, the phone's sheet, titled This Week's Focus by its host) it is just "Focus", in the outlined card the other sections have; with the rest
/// of the page it is This Week's Focus, in a tinted one.
private struct FocusSection: View {
    let dashboard: GoalsDashboard
    let alone: Bool
    @Environment(\.typography) private var typography

    var body: some View {
        GoalsBlock(title: alone ? GoalsPage.focusSectionTitle : GoalsPage.focusTitle, spacing: 16, card: alone ? .outlined : .tinted) {
            let focuses = dashboard.thisWeeksFocus ?? []
            if focuses.isEmpty {
                GoalsParagraph(text: nil, empty: "No focus for the week yet.")
            } else {
                ForEach(Array(focuses.enumerated()), id: \.offset) { index, focus in
                    if index > 0 { SectionCard.Rule() }      // between the foci, not around them
                    VStack(alignment: .leading, spacing: 6) {
                        Text(focus.title).font(typography.font(.body).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        if let action = focus.action { Text(action).noteText() }
                    }
                }
            }
        }
    }
}

/// How the year is going against the plan: its summary, and what is aligned with it and what is drifting.
private struct OverviewSection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        GoalsBlock(title: "Overview", spacing: 0) {
            GoalsParagraph(text: dashboard.yearRead?.summary, empty: "No summary of the year yet.")
            SignalLists(signals: dashboard.yearRead?.signals ?? [])
        }
    }
}

/// The year's signals under the two words they start with, in the order they are written.
private struct SignalLists: View {
    let signals: [String]
    @Environment(\.typography) private var typography

    var body: some View {
        let groups = GoalsSignals.groups(signals)
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 0) {
                if let label = group.label { GoalsSubheading(title: label) }
                GoalsBullets(items: group.items)
            }
            .padding(.top, group.label == nil ? typography.gap(from: .item, to: .text) : 0)   // a list of its own
        }
    }
}

/// How last week went: how it stands, in a sentence or two, and what was won, what was tense and what was learned.
private struct LastWeekSection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        GoalsBlock(title: "Last Week", spacing: 0, accessory: { if let status = dashboard.weekStatus { StatusPill(status: status) } }) {
            GoalsParagraph(text: dashboard.weeklyAssessment?.summary, empty: "No summary of the week yet.")
            ForEach([("Wins", dashboard.wins), ("Tensions", dashboard.tensions), ("Learnings", dashboard.learnings)], id: \.0) { title, items in
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        GoalsSubheading(title: title)
                        GoalsBullets(items: items)
                    }
                }
            }
        }
    }
}

/// The four habits as bars: the past week, the month and the year, each one bar of what was done of what could be, split by habit.
private struct HabitsSection: View {
    let dashboard: GoalsDashboard
    @Environment(\.typography) private var typography

    var body: some View {
        GoalsBlock(title: "Habits", spacing: 10) {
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
            Text(window.label).font(typography.font(.body)).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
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
            Text("\(window.percent)%").font(typography.font(.body)).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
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

/// Where each area of improvement stands: the plan's ranking as a chart, under the heading with no card around it, and a card of its own for each
/// area the check read: stacked on the Mac, and in a row to swipe through on the phone, with the next card showing at the right.
struct AreasSection: View {
    let dashboard: GoalsDashboard
    let areas: [GoalsDashboard.Area]
    @Environment(\.typography) private var typography

    /// Whether there is a chart or a card to show.
    static func hasContent(_ dashboard: GoalsDashboard, _ areas: [GoalsDashboard.Area]) -> Bool {
        areas.count >= PriorityChart.minimumAreas || dashboard.categoryAlignmentCards?.isEmpty == false
    }

    var body: some View {
        GoalsBlock(title: "Areas of Improvement", spacing: 16, card: .plain) {
            if areas.count >= PriorityChart.minimumAreas {
                ranking(areas).padding(.vertical, 16)      // room round the chart, which has no card to set it apart
            }
            cards(dashboard.categoryAlignmentCards ?? [])
        }
    }

    @ViewBuilder private func cards(_ cards: [GoalsDashboard.Card]) -> some View {
        if !cards.isEmpty {
            #if os(iOS)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: SectionCard.cardGap) {
                    ForEach(cards) { card in
                        areaCard(card).frame(maxHeight: .infinity, alignment: .top).sectionCard()
                            .containerRelativeFrame(.horizontal) { width, _ in cards.count > 1 ? width - SectionCard.peek - SectionCard.cardGap : width }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()      // the next card slides in from the screen's edge, not the page's
            #else
            VStack(alignment: .leading, spacing: 12) {
                ForEach(cards) { card in areaCard(card).sectionCard() }
            }
            #endif
        }
    }

    private func areaCard(_ card: GoalsDashboard.Card) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(card.title).font(typography.font(.body).weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let status = card.status.flatMap(GoalsStatus.init(rawValue:)) { StatusPill(status: status) }
            }
            Text(card.signal ?? "No strong signal this week.").noteText()
        }
    }
}

extension AreasSection {
    /// The chart with the ranking it numbers at its right, in the small size of the page's details, on every width: a name too long for
    /// the room left wraps.
    private func ranking(_ areas: [GoalsDashboard.Area]) -> some View {
        let list = VStack(alignment: .leading, spacing: 4) {
            ForEach(areas) { area in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(area.placement)").monospacedDigit().foregroundStyle(.secondary).frame(width: 16, alignment: .trailing)
                    Text(area.area).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(typography.font(.listDetail))
        return HStack(alignment: .center, spacing: 24) {
            PriorityChart(areas: areas).layoutPriority(1)
            list
            Spacer(minLength: 0)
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
        var rows = [("Review window", GoalsDates.range(dashboard.periodStart, dashboard.periodEnd))]
        if let days = dashboard.journalCoverage, let reviewed = days.yearToDateReviewedDays, let possible = days.yearToDatePossibleDays {
            rows.append(("Notes reviewed this year", "\(reviewed) of \(possible) days"))
        }
        if let plan = dashboard.sourceStatus?.developmentPlanPath { rows.append(("Development plan", plan)) }
        return rows
    }
}

// MARK: Pieces

/// A section: its heading over what it holds. No room separates a heading from what follows it but its own room below
/// (`Typography.gap`), which the heading carries, so the body is spaced on its own. A host that sets sections its own way
/// (`PageSectionStyle`) sets this one: its title, what stands beside it, and its body.
private struct GoalsBlock<Accessory: View, Content: View>: View {
    let title: String
    /// The room between the parts of the body.
    let spacing: CGFloat
    /// The card a host that sets sections its own way puts the body in.
    let card: SectionCard.Look
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content
    @Environment(\.pageSectionStyle) private var style

    init(title: String, spacing: CGFloat, card: SectionCard.Look = .outlined, @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.spacing = spacing
        self.card = card
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        let inner = VStack(alignment: .leading, spacing: spacing) { content }
        if let style {
            style.section(title, AnyView(accessory), AnyView(inner), card)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    GoalsHeading(title: title)
                    accessory
                }
                inner
            }
        }
    }
}

/// A section's heading, as the Feed sets the headings of a note.
private struct GoalsHeading: View {
    let title: String
    @Environment(\.typography) private var typography

    var body: some View {
        Text(title).font(typography.font(.heading(FeedMarkdown.sectionLevel))).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, typography.spaceAfter(heading: FeedMarkdown.sectionLevel)).accessibilityAddTraits(.isHeader)
    }
}

/// A label inside a section, a heading under the section's own, as the Feed has them.
private struct GoalsSubheading: View {
    let title: String
    @Environment(\.typography) private var typography

    var body: some View {
        Text(title).font(typography.font(.heading(FeedMarkdown.labelLevel))).fixedSize(horizontal: false, vertical: true)
            .padding(.top, typography.gap(from: .item, to: .heading(FeedMarkdown.labelLevel))).padding(.bottom, typography.spaceAfter(heading: FeedMarkdown.labelLevel))
            .accessibilityAddTraits(.isHeader)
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
