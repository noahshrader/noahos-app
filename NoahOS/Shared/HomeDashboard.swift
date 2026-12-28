import SwiftUI

/// Home's briefing, on the Mac and the phone alike, under the greeting: the weekly goals check's results (`GoalsContent`) as four sections. Your current picture with the week's focus
/// (the year's read and the week's priorities), last week's review (what went well, what to work on, and the week's habits), your life areas (how the plan ranks them, and how each is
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
    /// The room between one section and the next.
    static let sectionGap: CGFloat = 20
    /// The widest a paragraph that is not in a card runs, for a readable line.
    static let measure: CGFloat = 680
    /// A row's marker (a life area's symbol, a priority's number): a square of this side, and the room between it and the row's text.
    static let markerSide: CGFloat = 22
    static let markerGap: CGFloat = 10
}

extension View {
    /// A row's marker in its soft square (`HomeLayout.markerSide` by default), on `fill`.
    func homeMarker(side: CGFloat = HomeLayout.markerSide, fill: some ShapeStyle) -> some View {
        frame(width: side, height: side).background(RoundedRectangle(cornerRadius: Radius.small).fill(fill))
    }
}

// MARK: Your current picture and this week's focus

/// Home's opening, one outlined card: the year's read (a small label, the check's judgment as a heading, and its sentence or two in grey; a
/// check that wrote no headline has its summary instead), and under it the week's focus in a card tinted with the accent colour (its heading with the week it is for at the right, the seven days after the review, and up to three
/// priorities, each numbered, the check's sentence as it wrote it). The check's headline and summary of the focus are not shown: they say again what the priorities say. The year's read
/// and the week's focus are each shown as the check last wrote them, so one changes without the other.
struct HomeOpeningSection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let read = dashboard.yearRead { assessment(read) }
            focus.sectionCard(.tinted)
        }
        .sectionCard(.outlined)
    }

    private func assessment(_ read: GoalsDashboard.Read) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your Current Picture").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase).kerning(0.6)
            if let headline = read.headline { Text(headline).noteText(.heading(1)).accessibilityAddTraits(.isHeader) }
            if let supporting = read.headline == nil && read.shortSummary == nil ? read.summary : read.shortSummary {
                Text(supporting).noteText().foregroundStyle(.secondary).frame(maxWidth: HomeLayout.measure, alignment: .leading)
            }
        }
    }

    private var focus: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeTitleRow(detail: dashboard.focusPeriod.map { GoalsDates.range($0.start, $0.end) }) { Text("Your focus this week").homeCardTitle() }
            let priorities = Array((dashboard.thisWeeksFocus ?? []).prefix(3))
            if priorities.isEmpty { HomeEmptyText("No priorities for this week yet.") }
            ForEach(Array(priorities.enumerated()), id: \.offset) { index, priority in
                HStack(alignment: .top, spacing: HomeLayout.markerGap) {      // as a life area's row
                    Text("\(index + 1)")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Color.accentColor)
                        .homeMarker(fill: SectionCard.tint)
                        .accessibilityHidden(true)
                    Text(verbatim: priority).noteText().frame(maxWidth: HomeLayout.measure, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Priority \(index + 1): \(priority)")
            }
        }
    }
}

// MARK: Last week's review

/// Last week as a reflection: what went well over what to work on, one under the other and neither in a card of its own, each observation its headline in semibold over one paragraph in grey, the
/// check's `summary` (its assessment alone in a file from before summaries), apart from the next by the room between them and by no bullet, icon or rule. Nothing else is shown of an observation: the assessment,
/// example, why it matters, notes and confidence are the evidence under it, left to the note. Neither group is padded to match the other.
/// Above them, over a rule, the week's habits (`WeekHabits`): a fact of the week, where the trend over the weeks is Habit Consistency's.
struct HomeWeeklyReviewSection: View {
    let dashboard: GoalsDashboard

    var body: some View {
        let period = dashboard.reviewPeriod
        HomeSection(title: "Last Week’s Review", detail: GoalsDates.range(period.start, period.end)) {
            VStack(alignment: .leading, spacing: 20) {
                let habits = dashboard.latestHabits
                if !habits.isEmpty {
                    WeekHabits(habits: habits, daysRecorded: dashboard.daysRecorded)
                    SectionCard.Rule()
                }
                if let review = dashboard.weeklyReview {
                    group("What went well", symbol: "arrow.up.right", review.strengths ?? [], empty: "Nothing noted as going well.")
                    SectionCard.Rule()
                    group("What to work on", symbol: "lightbulb", review.improvements ?? [], empty: "Nothing noted to work on.")
                } else {
                    HomeEmptyText("No review of last week yet.")
                }
            }
        }
    }

    private func group(_ title: String, symbol: String, _ observations: [GoalsDashboard.Observation], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label { Text(title).homeCardTitle() } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
            if observations.isEmpty { HomeEmptyText(empty) }
            ForEach(Array(observations.enumerated()), id: \.offset) { _, observation in
                if observation.headline != nil || observation.paragraph != nil {
                    VStack(alignment: .leading, spacing: 4) {      // the room between observations tells them apart: no bullet, rule or card
                        if let headline = observation.headline { Text(headline).noteText().fontWeight(.semibold) }
                        if let paragraph = observation.paragraph { Text(paragraph).noteText().foregroundStyle(.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: Pieces

/// A section of Home under the opening card, in the grey panel: its title, with a detail in grey at the right where it has one (`HomeTitleRow`), and what it holds.
struct HomeSection<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HomeTitleRow(detail: detail) { Text(title).noteText(.heading(3)).accessibilityAddTraits(.isHeader) }
            content
        }
        .sectionCard(.panel)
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
    /// The title of a part of a section (Your focus this week, What went well, an area): the body's size, semibold.
    func homeCardTitle() -> some View { noteText().fontWeight(.semibold).accessibilityAddTraits(.isHeader) }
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
