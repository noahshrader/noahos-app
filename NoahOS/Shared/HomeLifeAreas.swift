import SwiftUI

/// The life areas, in the grey panel: how the plan ranks them (`LifeAreaPriorityChart`, its weights, as rows) over how each is going (`LifeAreaAssessmentCard`, the check's card for it), two across where there is room,
/// in the plan's order. The chart is the plan's priorities, never progress; the cards are the check's assessment.
struct HomeLifeAreasSection: View {
    let dashboard: GoalsDashboard
    /// The plan's areas, the first priority first.
    let areas: [GoalsDashboard.Area]

    var body: some View {
        let cards = dashboard.cards(inOrderOf: areas)
        HomeSection(title: "Your Life Areas") {
            VStack(alignment: .leading, spacing: 24) {      // the chart stands off the cards
                if !areas.isEmpty { LifeAreaPriorityChart(areas: areas) }
                if cards.isEmpty {
                    HomeEmptyText("No assessment of the areas yet.")
                } else {
                    ColumnGrid(maxColumns: 2, minColumnWidth: 300) {
                        ForEach(cards) { LifeAreaAssessmentCard(card: $0) }
                    }
                }
            }
        }
    }
}

/// Where the plan puts its weight (a priority, never progress), on the section's own background with no card or title: a row for each area, in the plan's order: its symbol, its name and a bar across as long as its weight is of the largest, in one colour, stronger as the weight is.
struct LifeAreaPriorityChart: View {
    let areas: [GoalsDashboard.Area]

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
    private func fill(_ area: GoalsDashboard.Area) -> Color { Color.accentColor.opacity(0.35 + 0.55 * share(area)) }
}

/// An area's symbol (`Planner.areaSymbol`) in a soft square of `side`, in the text's colour: one size and weight for every area, so that they sit together.
struct LifeAreaSymbol: View {
    let area: String
    let side: CGFloat

    var body: some View {
        Image(systemName: Planner.areaSymbol(for: area))
            .font(.system(size: side * 0.5, weight: .regular))
            .homeMarker(side: side, fill: Color.primary.opacity(Palette.Fill.soft))
            .accessibilityHidden(true)
    }
}

/// How an area is going, as the check assessed it: its symbol and name, its status in a word (coloured faintly where it is good news or a concern) and how it moved since the review
/// before, the check's paragraph on it, and, under a rule, what to consider next where the check wrote something.
struct LifeAreaAssessmentCard: View {
    let card: GoalsDashboard.Card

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
            if let next = card.nextConsideration {
                SectionCard.Rule()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next consideration").noteText(.listDetail).fontWeight(.semibold).foregroundStyle(.secondary)
                    Text(next).noteText().foregroundStyle(.secondary)
                }
            }
        }
        .areaCard()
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
        case .good: .green
        case .concern: .orange
        case .neutral: .secondary
        }
    }
}

private extension View {
    /// An area's card inside the section's grey panel: a faint wash over the panel, with room inside, as wide as its column and as tall as its row (the cards of a row line up), what it holds at the top.
    func areaCard() -> some View {
        frame(maxHeight: .infinity, alignment: .topLeading).padding(SectionCard.inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(radius: Radius.panel).fill(Color.primary.opacity(Palette.Fill.soft)))
    }
}
