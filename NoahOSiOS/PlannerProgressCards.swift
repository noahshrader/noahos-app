import SwiftUI

/// The top of the planner folder's list: two cards to swipe through, with the next showing at the right of the one in view, as the Areas of Improvement's do. This
/// Week's Focus, tinted with the accent, and Progress, in the grey of the year section below them (`SectionCard.panel`), each with its heading small at its top left, preceded by an icon in the accent colour (`Planner.focusSymbol`, `Planner.progressSymbol`; the heading's text is `cardHeading`'s), and
/// a glimpse of what it says (the check's overview of the week's foci, `thisWeeksFocusSummary`; the year's summary). The cards are one height, that of five lines of the text, however much there is to say: what does not fit is cut off at the card's end. A tap opens the whole of it in a sheet of its own (`PlannerProgressScreen`), `open` being what shows it.
struct PlannerProgressCards: View {
    /// How many lines of text a card has room for.
    private static let lines = 5

    let content: GoalsContent
    let open: (GoalsPage.Part) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: SectionCard.cardGap) {
                card(GoalsPage.focusTitle, symbol: Planner.focusSymbol, fill: SectionCard.tint, opens: .focus) { focus }
                card(Planner.progressTitle(), symbol: Planner.progressSymbol, fill: SectionCard.panel, opens: .rest) { progress }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()      // the next card slides in from the screen's edge, not the list's
    }

    private func card<Glimpse: View, Fill: ShapeStyle>(_ title: String, symbol: String, fill: Fill, opens part: GoalsPage.Part, @ViewBuilder glimpse: () -> Glimpse) -> some View {
        Button { open(part) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {      // the heading after its icon: the icon in the accent colour, as the planner's rows' are, the text as a card's heading is
                    Image(systemName: symbol).foregroundStyle(Color.accentColor)
                    Text(title)
                }
                .cardHeading()
                Text(" ").font(.subheadline).lineLimit(Self.lines, reservesSpace: true).frame(maxWidth: .infinity, alignment: .leading).hidden()      // the room for `lines` of text, which scales with the text size
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 4) { glimpse() }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)      // in that room, where what does not fit is cut off
                    }
            }
            .frame(maxHeight: .infinity, alignment: .top)      // as tall as the other card, whatever the heading's icon makes of its own height
            .cardPanel(fill)
        }
        .buttonStyle(.plain)
        .containerRelativeFrame(.horizontal) { width, _ in width - SectionCard.peek - SectionCard.cardGap }
    }

    /// The check's overview of the week's foci, or their titles where a check wrote none.
    @ViewBuilder private var focus: some View {
        let titles = dashboard?.thisWeeksFocus?.map(\.title) ?? []
        if let summary = dashboard?.thisWeeksFocusSummary {
            Text(summary).font(.subheadline)
        } else if titles.isEmpty {
            Text(dashboard == nil ? "" : "No focus for the week yet.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            ForEach(titles.prefix(3), id: \.self) { Text($0).font(.subheadline.weight(.semibold)).lineLimit(2) }
        }
    }

    /// How the year is going.
    @ViewBuilder private var progress: some View {
        if let summary = dashboard?.yearRead?.summary {
            Text(summary).font(.subheadline)
        }
        switch content {
        case .missing: Text("No goals check yet").font(.subheadline).foregroundStyle(.secondary)
        case .unreadable: Text("The goals check cannot be read").font(.subheadline).foregroundStyle(.secondary)
        case .loading, .ready: EmptyView()
        }
    }

    private var dashboard: GoalsDashboard? {
        if case .ready(let dashboard, _) = content { dashboard } else { nil }
    }
}
