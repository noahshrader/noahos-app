import SwiftUI

/// The life areas, under a heading (`HomeHeading`) and in no card of their own: how the plan ranks them (`LifeAreaPriorityChart`, its weights, as rows) over how each is going (`LifeAreaAssessmentCard`, the check's card for it),
/// in the plan's order: the plan's first three areas (`GoalsDashboard.priorityCount`) in outlined cards, each across the whole width, then the others in grey cards, two across where there is room. The chart is the plan's priorities, never progress; the cards are the check's assessment.
struct HomeLifeAreasSection: View {
    let dashboard: GoalsDashboard
    /// The plan's areas, the first priority first.
    let areas: [GoalsDashboard.Area]

    var body: some View {
        let cards = dashboard.priorityCards(inOrderOf: areas)
        VStack(alignment: .leading, spacing: 16) {
            HomeHeading(title: "My Life Areas")
            VStack(alignment: .leading, spacing: 24) {      // the chart stands off the cards
                if !areas.isEmpty { LifeAreaPriorityChart(areas: areas) }
                if cards.priority.isEmpty && cards.others.isEmpty {
                    HomeEmptyText("No assessment of the areas yet.")
                } else {
                    VStack(alignment: .leading, spacing: SectionCard.cardGap) {
                        ForEach(cards.priority) { LifeAreaAssessmentCard(card: $0, isPriority: true) }      // the plan's focus, each across the whole width
                        if !cards.others.isEmpty {
                            ColumnGrid(maxColumns: 2, minColumnWidth: 300) {
                                ForEach(cards.others) { LifeAreaAssessmentCard(card: $0) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Where the plan puts its weight (a priority, never progress), on the page with no card or title of its own: a row for each area, in the plan's order: its symbol, its name and a bar across as long as its weight is of the largest, in one colour, stronger as the weight is.
struct LifeAreaPriorityChart: View {
    let areas: [GoalsDashboard.Area]
    @Environment(\.accentTint) private var accentTint

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: HomeLayout.markerGap, verticalSpacing: 8) {
            ForEach(areas) { area in
                GridRow {
                    LifeAreaSymbol(area: area.area, side: HomeLayout.markerSide)
                    Text(area.label).noteText(.listDetail)
                    GeometryReader { proxy in      // the bar over a faint track the width of the row, so each is seen against the whole
                        RoundedRectangle(radius: Radius.bar).fill(Color.primary.opacity(Palette.Fill.soft))
                            .overlay(alignment: .leading) {
                                RoundedRectangle(radius: Radius.bar).fill(fill(area)).frame(width: max(4, proxy.size.width * share(area)))
                            }
                    }
                    .frame(height: 8)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(area.label): priority \(area.placement) of \(areas.count), weight \(area.weight)")
            }
        }
    }

    private var maxWeight: Double { Double(max(areas.map(\.weight).max() ?? 1, 1)) }
    private func share(_ area: GoalsDashboard.Area) -> Double { max(Double(area.weight), 0) / maxWeight }
    private func fill(_ area: GoalsDashboard.Area) -> Color { accentTint.opacity(0.35 + 0.55 * share(area)) }
}

/// An area's symbol (`Planner.areaSymbol`) in a soft square of `side`, in the text's colour: one size and weight for every area, so that they sit together.
struct LifeAreaSymbol: View {
    let area: String
    let side: CGFloat

    var body: some View {
        Image(systemName: Planner.areaSymbol(for: area))
            .font(.system(size: side * 0.5, weight: .regular))
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: Radius.small).fill(Color.primary.opacity(Palette.Fill.soft)))
            .accessibilityHidden(true)
    }
}

/// How an area is going, as the check assessed it: its symbol and name, its status in a word (coloured faintly where it is good news or a concern) and how it moved since the review
/// before, the check's paragraph on it, and, under a rule, what to consider next where the check wrote something.
struct LifeAreaAssessmentCard: View {
    @Environment(\.typography) private var typography
    let card: GoalsDashboard.Card
    /// The area is one of the plan's focus: its card is outlined, not grey.
    var isPriority = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                LifeAreaSymbol(area: card.title, side: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.label).homeCardTitle()
                    status
                }
            }
            if let signal = card.signal { Text(signal).noteText() } else { HomeEmptyText("No assessment this week.") }
            if !card.consideringNext.isEmpty {
                SectionCard.Rule()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Considerations").noteText(.listDetail).fontWeight(.semibold).foregroundStyle(.secondary)
                    HomeBulletList(items: card.consideringNext)
                }
            }
        }
        .homeCard(isPriority ? .outlined : .panel)
        .accessibilityElement(children: .combine)
    }

    /// The status and the change, on one line: "Needs attention · Improved".
    @ViewBuilder private var status: some View {
        let change = card.goalsChange?.title
        if let status = card.goalsStatus {
            (Text(status.title).foregroundStyle(color(status.tone)) + Text(change.map { " · \($0)" } ?? "").foregroundStyle(.secondary))
                .noteText(.listDetail)
        } else if let change {
            Text(change).noteText(.listDetail).foregroundStyle(.secondary)
        }
    }

    private func color(_ tone: GoalsStatus.Tone) -> Color {
        switch tone {
        case .good: AccentTheme.status(.good, accent: typography.accent) ?? .green      // the theme's sage and clay, not the system's green and orange
        case .concern: AccentTheme.status(.concern, accent: typography.accent) ?? .orange
        case .neutral: .secondary
        }
    }
}
