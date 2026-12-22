import SwiftUI

/// What Progress says, section after section, on every screen it is shown on: how the year is going, how last week went, the
/// habits and the areas of improvement, all read from the weekly check's progress note. Nothing here is written: the check is run
/// outside the app, and the page follows its note. The host puts it in a scroll view (it has no
/// title). Its headings are set as the Feed sets those of a note (`Typography.gap`).
struct GoalsPage: View {
    let content: GoalsContent
    /// The note the weekly check writes its results to, for what the page says without one.
    let progressNote: String

    @Environment(\.typography) private var typography
    @Environment(\.pageSectionStyle) private var sectionStyle

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            switch content {
            case .missing:
                SidebarNotice(title: "No goals check yet", text: "The weekly goals check writes its results to “\(progressNote)”. They show here once it has run.")
            case .unreadable(let problem):
                SidebarNotice(title: "The goals check cannot be read", text: "\(problem) It is in “\(progressNote)”.")
            case .ready(let dashboard, let areas):
                FocusSection()
                OverviewSection(dashboard: dashboard).padding(.top, sectionRoom)
                LastWeekSection(dashboard: dashboard).padding(.top, sectionRoom)
                HabitsSection(dashboard: dashboard).padding(.top, sectionRoom)
                if AreasSection.hasContent(dashboard, areas) { AreasSection(dashboard: dashboard, areas: areas).padding(.top, sectionRoom) }
                SourceDetails(dashboard: dashboard).padding(.top, sectionStyle == nil ? typography.gap(from: .text, to: .other) : SectionCard.gap)      // as far from the last card as the sections are from each other
                    .padding(.horizontal, sectionStyle?.inset ?? 0)       // in line with what is in the sections
            }
        }
    }

    /// The room above a section but the first: the room above a heading that the Feed gives its own (a host that sets the sections its own
    /// way gives them theirs).
    private var sectionRoom: CGFloat { sectionStyle == nil ? typography.gap(from: .other, to: .heading(FeedMarkdown.sectionLevel)) : 0 }
}

/// This week's focus, above the rest: a faint panel under a heading of its own that is there for what the weekly check will put in it, and empty until it does.
private struct FocusSection: View {
    var body: some View {
        GoalsBlock(title: "This Week’s Focus", spacing: 0, card: .filled) { EmptyView() }
    }
}

/// How the year is going against the plan: its summary, and what is aligned with it and what is drifting.
private struct OverviewSection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        GoalsBlock(title: "Overview", spacing: 0) {
            let groups = GoalsSignals.groups(dashboard.yearRead?.signals ?? [])
            GoalsSummary(title: "Overview", text: dashboard.yearRead?.summary, empty: "No summary of the year yet.", hasMore: !groups.isEmpty) {
                SignalLists(groups: groups)
            }
        }
    }
}

/// The year's signals under the two words they start with, in the order they are written.
private struct SignalLists: View {
    let groups: [GoalsSignals.Group]
    @Environment(\.typography) private var typography

    var body: some View {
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
            let lists = [("Wins", dashboard.wins), ("Tensions", dashboard.tensions), ("Learnings", dashboard.learnings)].filter { !$0.1.isEmpty }
            GoalsSummary(title: "Last Week", text: dashboard.weeklyAssessment?.summary, empty: "No summary of the week yet.", hasMore: !lists.isEmpty) {
                ForEach(lists, id: \.0) { title, items in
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

    /// The room the next card shows in at the right of the one in view, and between the cards.
    private static let peek: CGFloat = 36, cardGap: CGFloat = 12

    @ViewBuilder private func cards(_ cards: [GoalsDashboard.Card]) -> some View {
        if !cards.isEmpty {
            #if os(iOS)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Self.cardGap) {
                    ForEach(cards) { card in
                        areaCard(card).frame(maxHeight: .infinity, alignment: .top).sectionCard()
                            .containerRelativeFrame(.horizontal) { width, _ in cards.count > 1 ? width - Self.peek - Self.cardGap : width }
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
            Text(card.signal ?? "No strong signal this week.").noteText().foregroundStyle(.secondary)
        }
    }
}

extension AreasSection {
    /// The chart with the ranking it numbers at its right, in the small size of the page's details; under it where the page is too narrow for both.
    private func ranking(_ areas: [GoalsDashboard.Area]) -> some View {
        let list = VStack(alignment: .leading, spacing: 4) {
            ForEach(areas) { area in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(area.placement)").monospacedDigit().foregroundStyle(.secondary).frame(width: 16, alignment: .trailing)
                    Text(area.area)
                }
            }
        }
        .font(typography.font(.listDetail))
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 24) { PriorityChart(areas: areas); list; Spacer(minLength: 0) }
            VStack(spacing: 12) { PriorityChart(areas: areas); list }.frame(maxWidth: .infinity)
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
    /// Whether a "More" ends the paragraph, for one that opens the rest of its section.
    var more = false

    var body: some View {
        if let text, !text.isEmpty {
            (more ? Text("\(Text(text)) \(Text("More").foregroundStyle(.secondary))") : Text(text)).noteText()
        } else {
            Text(empty).noteText().italic().foregroundStyle(.tertiary)
        }
    }
}

/// A section that is its opening paragraph and, when there is more (`hasMore`), the rest of it, which is not shown until it is asked for. On the Mac
/// the paragraph ends with "More", and a click opens the rest in the card, with "Less" at its end to close it again; on the phone the card is the
/// paragraph alone, and a tap brings the whole section up in a sheet, which scrolls.
private struct GoalsSummary<More: View>: View {
    /// The section's name, which the sheet is titled with.
    let title: String
    let text: String?
    let empty: String
    let hasMore: Bool
    @ViewBuilder let more: More
    @State private var isOpen = false

    var body: some View {
        if !hasMore {
            GoalsParagraph(text: text, empty: empty)
        } else {
            #if os(macOS)
            VStack(alignment: .leading, spacing: 0) {
                if isOpen {
                    GoalsParagraph(text: text, empty: empty)
                    more
                    Button("Less") { withAnimation { isOpen = false } }
                        .buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 8)
                } else {
                    opener(more: true)
                }
            }
            #else
            opener(more: false).sheet(isPresented: $isOpen) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            GoalsParagraph(text: text, empty: empty)
                            more
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isOpen = false } } }
                }
                .presentationDetents([.medium, .large])
            }
            #endif
        }
    }

    /// The paragraph as what opens the rest, ending in "More" where it says so.
    private func opener(more: Bool) -> some View {
        Button { withAnimation { isOpen = true } } label: {
            GoalsParagraph(text: text, empty: empty, more: more)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the rest of \(title)")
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
