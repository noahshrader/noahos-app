import SwiftUI

/// The planner's cards, at the top of the phone's Notes list and of the Mac's Home page (under its greeting, `HomeHeader`): three cards to swipe through (the Mac's trackpad and mouse scroll them sideways), with the next showing at the right of the one in view.
/// On the Mac a click on a card that is only peeking in at an edge brings it into view, and a click on the one in view opens it.
/// The day's note, tinted with the accent (when there is one), This Week and Progress, in the grey of the cards of a list's groups (`SectionCard.panel`), each with its heading small at its top left, preceded by an icon in the accent colour (`Planner.dayNoteSymbol`, `Planner.focusSymbol`, `Planner.progressSymbol`; the heading's text is `cardHeading`'s: the note's title, or the part's), and
/// a glimpse of what it says (the day's habits, its checklist under "Habits", checked or open, or where it has none the note's first lines, `NotePreview`; the check's overview of the week's foci, `thisWeeksFocusSummary`; the year's summary). The cards are one height, that of five lines of the text, however much there is to say: what does not fit is cut off at the card's end. A tap on the day's note goes to the note (`openNote`); a tap on the others opens the whole of it in a sheet of its own (`PlannerProgressScreen`), `open` being what shows it.
struct PlannerProgressCards: View {
    /// The day's note, as the first card shows it.
    struct Day: Equatable {
        let id: String
        let title: String
        let symbol: String
        /// The day's habits (its checklist under `Planner.habitsHeading`), checked or not; when it has none, what the note says (`preview`) is shown instead.
        let habits: [NotePreview.CheckItem]
        let preview: [String]
    }

    /// How many lines of text a card has room for.
    private static let lines = 5

    let day: Day?
    let content: GoalsContent
    let openNote: (String) -> Void
    let open: (GoalsPage.Part) -> Void

    private enum CardID: Hashable { case day, focus, progress }
    /// The cards that are in view (all of them but the part of a card that peeks in at an edge).
    @State private var inView: Set<CardID> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: SectionCard.cardGap) {
                    if let day {
                        card(.day, day.title, symbol: day.symbol, fill: SectionCard.tint, proxy: proxy, opens: { openNote(day.id) }) { dayGlimpse(day) }
                    }
                    card(.focus, GoalsPage.focusTitle, symbol: Planner.focusSymbol, fill: SectionCard.panel, proxy: proxy, opens: { open(.focus) }) { focus }
                    card(.progress, Planner.progressTitle(), symbol: Planner.progressSymbol, fill: SectionCard.panel, proxy: proxy, opens: { open(.rest) }) { progress }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()      // the next card slides in from the screen's edge, not the list's
        }
    }

    /// What a tap (a click) on a card does: opens it, but on the Mac, where it is only peeking in at an edge, brings it into view first.
    private func tapped(_ id: CardID, proxy: ScrollViewProxy, opens action: @escaping () -> Void) {
        #if os(macOS)
        if !inView.contains(id) {
            withAnimation { proxy.scrollTo(id, anchor: id == .progress ? .trailing : .leading) }
            return
        }
        #endif
        action()
    }

    private func card<Glimpse: View, Fill: ShapeStyle>(_ id: CardID, _ title: String, symbol: String, fill: Fill, proxy: ScrollViewProxy, opens action: @escaping () -> Void, @ViewBuilder glimpse: () -> Glimpse) -> some View {
        Button(action: { tapped(id, proxy: proxy, opens: action) }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {      // the heading after its icon: the icon in the accent colour, the text as a card's heading is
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
        .id(id)
        .onScrollVisibilityChange(threshold: 0.9) { visible in
            if visible { inView.insert(id) } else { inView.remove(id) }
        }
    }

    /// The day's habits as a checklist, a checked one filled in the accent colour and struck through and the others open, or, where the note has none, its first lines.
    @ViewBuilder private func dayGlimpse(_ day: Day) -> some View {
        if day.habits.isEmpty {
            Text(day.preview.joined(separator: "\n")).font(.subheadline)
        } else {
            ForEach(Array(day.habits.enumerated()), id: \.offset) { _, habit in
                Label {
                    Text(habit.title).strikethrough(habit.isDone).foregroundStyle(habit.isDone ? .secondary : .primary).lineLimit(1)      // as a checked task is in the note
                } icon: {
                    Image(systemName: habit.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(habit.isDone ? Color.accentColor : Color.secondary)
                }
                .font(.subheadline)
                .accessibilityValue(habit.isDone ? "Done" : "Not done")
            }
        }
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

extension View {
    /// The heading of a card, at its top left: the same size on every card (subheadline, semibold, the size the Planner's cards say things in and under the body's, which the
    /// Progress sheets' cards do), in the standard text colour.
    fileprivate func cardHeading() -> some View { font(.subheadline.weight(.semibold)) }

    /// The content in a card of `fill` (`SectionCard.panel` or `SectionCard.tint`), with room inside, as wide as it is given.
    fileprivate func cardPanel<Fill: ShapeStyle>(_ fill: Fill) -> some View {
        padding(SectionCard.inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(radius: Radius.panel).fill(fill))
    }
}

extension VaultCore {
    /// The day's note, as the planner's first card shows it: nil while dailies are not kept, and until the note is made.
    var plannerCardsDay: PlannerProgressCards.Day? {
        state.daysNote(in: index).map { note in
            let text = index.texts[note.id] ?? ""
            return .init(id: note.id, title: note.title, symbol: Planner.dayNoteSymbol(), habits: NotePreview.checklist(under: Planner.habitsHeading, in: text),
                         preview: NotePreview.lines(of: text, title: note.title))
        }
    }
}
