import SwiftUI

/// Home's briefing, on the Mac and the phone alike, under the greeting: the weekly goals check's results (`GoalsContent`) as four sections. The big picture with the week's focus
/// (the year's read and the week's priorities), last week (what went well, what to work on, and the week's habits), your life areas (how the plan ranks them, and how each is
/// going) and habit consistency (the weekly trend). All of it is read on the page: nothing rolls up and nothing opens elsewhere. Columns follow the width the page is given
/// (`ColumnGrid`), not the device, so a narrow Mac window stacks as the phone does. Nothing here is written, and nothing is said that the check did not write.
struct HomeDashboard: View {
    let content: GoalsContent
    /// The note the weekly check writes its results to, for what Home says without one.
    let progressNote: String

    var body: some View {
        switch content {
        case .loading:
            EmptyView()      // for the moment it takes to read the note: nothing, not that there is none
        case .missing:
            SidebarNotice(title: "No goals check yet", text: "The weekly goals check writes its results to “\(progressNote)”. They show here once it has run.")
        case .unreadable(let problem):
            SidebarNotice(title: "The goals check cannot be read", text: "\(problem) It is in “\(progressNote)”.")
        case .ready(let dashboard, let areas):
            VStack(alignment: .leading, spacing: HomeLayout.sectionGap) {
                HomeOpeningSection(dashboard: dashboard)
                HomeWeeklyReviewSection(dashboard: dashboard)
                HomeLifeAreasSection(dashboard: dashboard, areas: areas)
                HomeHabitConsistencySection(dashboard: dashboard)
            }
        }
    }
}

/// The measures Home's sections share.
enum HomeLayout {
    /// The widest the page is, which it is centered at on the Mac: two area cards across, each at a comfortable measure.
    static let maxWidth: CGFloat = 960
    /// The room at the page's left and right, and below its last section (the page ends as far from the cards' edge as the screen's side does): on the Mac, between the column and the sidebars on either side (more than the sidebars' own insets, since the page is the one to read); on the phone, between it and the screen's edges.
    static let sideInsetMac: CGFloat = 44
    static let sideInsetPhone: CGFloat = 22
    /// From a Mac page's left edge to its column's (`pageColumn`), in a page `width` wide: the room at the side, and half of what the page has beyond the column at its widest.
    static func columnLeft(inPageOf width: CGFloat) -> CGFloat { sideInsetMac + max(0, (width - maxWidth - 2 * sideInsetMac) / 2) }
    /// The room between one section and the next.
    static let sectionGap: CGFloat = 20
    /// The widest a paragraph that is not in a card runs, for a readable line.
    static let measure: CGFloat = 680
    /// A life area's symbol in the priorities chart: a square of this side, and the room between it and the area's name.
    static let markerSide: CGFloat = 22
    static let markerGap: CGFloat = 10
}

// MARK: The big picture and this week's focus

/// Home's opening, under the greeting: two cards, one under the other, each across the width, Big Picture on top.
/// Big Picture, outlined: the year's read (`GoalsDashboard.Read.text`) under its title. Focus this week, in the grey panel: its title with the week it is for at the
/// right (the seven days after the review) and up to three priorities, each a plain grey number beside its headline over its summary. With no read of the year the focus card stands alone, across the
/// width. The check's headline and summary of the focus are not shown: they say again what the priorities say.
struct HomeOpeningSection: View {
    let dashboard: GoalsDashboard
    @Environment(\.typography) private var typography

    var body: some View {
        VStack(alignment: .leading, spacing: SectionCard.cardGap) {
            if let text = dashboard.yearRead?.text { bigPicture(text).homeCard(.outlined) }
            focus.homeCard(.panel)
        }
    }

    private func bigPicture(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeCardLabel("Big Picture", symbol: "binoculars")
            Text(text).noteText()
        }
    }

    /// A priority's headline in semibold over its summary in grey, left aligned with it; a priority with no headline (one a check wrote as a plain sentence) is that sentence in the text colour.
    @ViewBuilder private func priorityText(_ priority: GoalsDashboard.FocusItem) -> some View {
        if let headline = priority.headline {
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).homeHeadline()
                if let summary = priority.summary { Text(summary).noteText(.subtext).foregroundStyle(.secondary) }
            }
        } else if let summary = priority.summary {
            Text(summary).noteText()
        }
    }

    private var focus: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeTitleRow(detail: dashboard.focusPeriod.map { GoalsDates.range($0.start, $0.end) }) {
                HomeCardLabel("Focus this week", symbol: "scope")
            }
            let priorities = Array((dashboard.thisWeeksFocus ?? []).prefix(3))
            if priorities.isEmpty { HomeEmptyText("No priorities for this week yet.") }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(priorities.enumerated()), id: \.offset) { index, priority in
                    HStack(alignment: .firstTextBaseline, spacing: HomeCardLabel.gap) {      // the number on the headline's line, centred under the title's icon, and the text where the title's starts
                        Text("\(index + 1).").noteText().monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: HomeCardLabel.iconColumn(typography))
                            .accessibilityHidden(true)
                        priorityText(priority).frame(maxWidth: HomeLayout.measure, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Priority \(index + 1): \([priority.headline, priority.summary].compactMap { $0 }.joined(separator: ". "))")
                }
            }
        }
    }
}

// MARK: Last week's review

/// Last week as a reflection, under a heading (`HomeHeading`: "Last Week", with the review's dates at the right of its line) and, under it, a grey card for what went well and one for what to work on, side by side,
/// half the width each (`ProportionalPair`), and under them the week's habits across the width (`WeekHabits`: a fact of the week, where the trend over the weeks is Habit Consistency's). Each observation is its headline in semibold over one paragraph in grey, the
/// check's `summary` (its assessment alone in a file from before summaries), apart from the next by the room between them and by no bullet, icon or rule. Nothing else is shown of an observation: the assessment,
/// example, why it matters, notes and confidence are the evidence under it, left to the note. Neither group is padded to match the other.
struct HomeWeeklyReviewSection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        let period = dashboard.reviewPeriod
        VStack(alignment: .leading, spacing: 16) {
            HomeHeading(title: "Last Week", detail: GoalsDates.range(period.start, period.end))
            if let review = dashboard.weeklyReview {
                ProportionalPair(leadingShare: 0.5) {
                    group("What went well", symbol: "arrow.up.right", review.strengths ?? [], empty: "Nothing noted as going well.").homeCard(.panel)
                    group("What to work on", symbol: "bolt", review.improvements ?? [], empty: "Nothing noted to work on.").homeCard(.panel)
                }
            } else {
                HomeEmptyText("No review of last week yet.")
            }
            let habits = dashboard.latestHabits
            if !habits.isEmpty { WeekHabits(habits: habits, daysRecorded: dashboard.daysRecorded).sectionCard(.panel) }
        }
    }

    private func group(_ title: String, symbol: String, _ observations: [GoalsDashboard.Observation], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HomeCardLabel(title, symbol: symbol)
            if observations.isEmpty { HomeEmptyText(empty) }
            ForEach(Array(observations.enumerated()), id: \.offset) { _, observation in
                if observation.headline != nil || observation.paragraph != nil || !observation.points.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {      // the room between observations tells them apart: no bullet, rule or card
                        if let headline = observation.headline { Text(headline).homeHeadline() }
                        if !observation.points.isEmpty {
                            HomeBulletList(items: observation.points)
                        } else if let paragraph = observation.paragraph {
                            Text(paragraph).noteText(.subtext).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: Pieces

/// Concise supporting points beneath an observation or life-area assessment.
struct HomeBulletList: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text(item).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .noteText(.subtext)
        .foregroundStyle(.secondary)
    }
}

/// A card's title with its icon in the next text level down (secondary): the icon centred in a column of its own (`iconColumn`), the title a gap (`gap`) after it, so what is under the title can line up
/// with both (the focus card's numbers under the icon, their text under the title). The font is set on the row, so the icon takes the title's size as the title's size changes.
struct HomeCardLabel: View {
    let title: String
    let symbol: String
    @Environment(\.typography) private var typography

    init(_ title: String, symbol: String) { self.title = title; self.symbol = symbol }

    /// The width of the icon's column: room for any icon at the title's size, and for a list's number under it.
    static func iconColumn(_ typography: Typography) -> CGFloat { (typography.size(.cardTitle) * 1.5).rounded() }
    /// The room between the icon's column and the title.
    static let gap: CGFloat = 6

    var body: some View {
        HStack(spacing: Self.gap) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: Self.iconColumn(typography))
                .accessibilityHidden(true)
            Text(title).homeCardTitle()
        }
        .font(typography.font(.cardTitle))
    }
}

/// The heading that opens a part of Home with no card round it (Last Week, My Life Areas, Habit Consistency): its title as a small label, a dotted line (`HeadingRule`) across the rest of the row, as Tasks' headings have, and, where there is
/// one, its detail (the dates it is for) in grey at the far right, a heading's gap (`HeadingGap`) from the line, as a chevron is in Tasks.
struct HomeHeading: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 0) {
            Text(title).homeEyebrow().lineLimit(1).fixedSize().layoutPriority(1)
            HeadingGap()
            HeadingRule()
            if let detail {
                HeadingGap()
                HomeDetailText(detail).lineLimit(1).fixedSize()
            }
        }
    }
}

/// A title with a detail in grey at the right of its line, or, where the two do not fit on one line (a phone), under it; the title alone where there is no detail.
struct HomeTitleRow<Title: View>: View {
    let detail: String?
    @ViewBuilder let title: Title

    var body: some View {
        if let detail {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    HomeDetailText(detail).fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) { title; HomeDetailText(detail) }
            }
        } else {
            title
        }
    }
}

/// The detail beside or under a title: the small size, in grey.
struct HomeDetailText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).noteText(.listDetail).foregroundStyle(.secondary) }
}

/// What a section or a card says where the check wrote nothing for it.
struct HomeEmptyText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).noteText().foregroundStyle(.secondary) }
}

extension View {
    /// A card of Home that fills the height of its row (the cards of a row line up), what it holds at the top, in `look`.
    func homeCard(_ look: SectionCard.Look) -> some View {
        frame(maxHeight: .infinity, alignment: .topLeading).sectionCard(look)
    }

    /// The headline of a priority or an observation, and a habit's count: the body's size, semibold.
    func homeHeadline() -> some View { noteText().fontWeight(.semibold) }

    /// The title of a part of a section (Focus this week, What went well, an area): `Typography.Role.cardTitle`.
    func homeCardTitle() -> some View { noteText(.cardTitle).accessibilityAddTraits(.isHeader) }

    /// The small label of a section's heading (`HomeHeading`): small, semibold, in capitals, in grey.
    func homeEyebrow() -> some View {
        font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase).kerning(0.6).accessibilityAddTraits(.isHeader)
    }
}

/// Views in rows of columns of one width: as many columns as fit at `minColumnWidth`, up to `maxColumns`, and one where the width allows no more (a phone, a narrow window). Each row is as
/// tall as its tallest view, and its views are offered that height, so the cards of a row line up; a last row that is short leaves its columns empty, at the left.
struct ColumnGrid: Layout {
    var maxColumns: Int
    var minColumnWidth: CGFloat
    var spacing: CGFloat = SectionCard.cardGap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? CGFloat(maxColumns) * minColumnWidth + CGFloat(maxColumns - 1) * spacing
        let heights = rowHeights(width: width, subviews: subviews)
        return CGSize(width: width, height: heights.reduce(0, +) + CGFloat(max(heights.count - 1, 0)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(for: bounds.width), columnWidth = columnWidth(bounds.width, columns)
        var y = bounds.minY
        for (row, height) in rowHeights(width: bounds.width, subviews: subviews).enumerated() {
            for column in 0..<columns {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (columnWidth + spacing), y: y), proposal: ProposedViewSize(width: columnWidth, height: height))
            }
            y += height + spacing
        }
    }

    private func columns(for width: CGFloat) -> Int { max(1, min(maxColumns, Int((width + spacing) / (minColumnWidth + spacing)))) }
    private func columnWidth(_ width: CGFloat, _ columns: Int) -> CGFloat { max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)) }

    /// Each row's height: its tallest view's, at the column's width.
    private func rowHeights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let columns = columns(for: width), columnWidth = columnWidth(width, columns)
        return stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)].map { $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }.max() ?? 0
        }
    }
}

/// Two views side by side, the first `leadingShare` of the width and the second the rest, as tall as the taller, both level at the top; one under the other, each across the width, where the
/// width is under `stacksBelow` (a phone, a small window). One view alone takes the whole width.
struct ProportionalPair: Layout {
    var leadingShare: CGFloat
    var spacing: CGFloat = SectionCard.cardGap
    var stacksBelow: CGFloat = 560

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? stacksBelow * 1.5
        let widths = columnWidths(width, count: subviews.count)
        let heights = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: isStacked(width, subviews.count) ? heights.reduce(0, +) + CGFloat(max(heights.count - 1, 0)) * spacing : heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = columnWidths(bounds.width, count: subviews.count)
        let heights = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        var x = bounds.minX, y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            if isStacked(bounds.width, subviews.count) {
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: widths[index], height: heights[index]))
                y += heights[index] + spacing
            } else {
                subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: widths[index], height: heights.max()))
                x += widths[index] + spacing
            }
        }
    }

    private func isStacked(_ width: CGFloat, _ count: Int) -> Bool { count > 1 && width < stacksBelow }

    private func columnWidths(_ width: CGFloat, count: Int) -> [CGFloat] {
        guard count > 1, !isStacked(width, count) else { return Array(repeating: width, count: count) }
        let room = width - spacing
        return [room * leadingShare, room * (1 - leadingShare)]
    }
}
