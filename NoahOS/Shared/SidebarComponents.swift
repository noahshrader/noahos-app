import SwiftUI

/// The pieces Tasks, Goals and the Feed are made of on every screen they are shown on, so that they look alike and look like notes.

/// A section's heading in the right sidebar: its title, a note beside it, a dotted line across the rest of the row and, when there is something under it, a chevron at the far right that rolls it up.
struct SidebarHeading: View {
    let title: String
    var detail: String?
    var color = Color.primary
    /// Whether the section is rolled up and what rolls it up or opens it, for a heading that has something under it: a chevron at the far right does
    /// it, and so does a click on the heading. Nil for one with nothing to roll up, which has no chevron.
    var fold: Fold?
    /// The height of the line the heading is centered on, at least: the Mac's first heading of Tasks is on the line of the sidebar's own header ("NoahOS") and of Home's and the Feed's titles,
    /// centered on it as they are. Nil: as tall as its text.
    var lineHeight: CGFloat?
    @Environment(\.typography) private var typography

    struct Fold {
        let isCollapsed: Bool
        let toggle: () -> Void
    }

    var body: some View {
        if let fold {
            Button(action: fold.toggle) { line(fold) }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityHint(fold.isCollapsed ? "Show" : "Hide")
                .accessibilityAddTraits(.isHeader)
        } else {
            line(nil).accessibilityAddTraits(.isHeader)
        }
    }

    /// The title and its date, then a line across the rest of the row, centred on the text, a title-and-date's own gap from the text and from the
    /// chevron at the end (or from the edge, where there is none).
    private func line(_ fold: Fold?) -> some View {
        return HStack(spacing: 0) {
            Text("\(Text(title).font(typography.font(.heading(5))).foregroundStyle(color))\(Text(detail.map { "  \($0)" } ?? "").font(typography.font(.taskDate)).foregroundStyle(.secondary))")
                .lineLimit(1).fixedSize().layoutPriority(1)   // the line takes what is left, not the title's room
            HeadingGap()
            HeadingRule()
            if let fold {
                HeadingGap()
                FoldChevron(isFolded: fold.isCollapsed).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: lineHeight)
        .contentShape(Rectangle())
    }
}

/// The line across the rest of a section heading's row (Tasks' `SidebarHeading` and the phone's `FoldableHeader`, Home's `HomeHeading`): dotted, in the tertiary grey (a step darker than the separator's). It takes the room it is given
/// along the row and is as tall as a dot.
struct HeadingRule: View {
    private static let dot: CGFloat = 1.5
    /// From the middle of one dot to the next.
    private static let period: CGFloat = 6

    var body: some View {
        RuleLine()
            .stroke(Color(Palette.Line.rule), style: StrokeStyle(lineWidth: Self.dot, lineCap: .round, dash: [0, Self.period]))      // a dash of no length, rounded, is a dot
            .frame(height: Self.dot)
    }

    /// A horizontal line through the middle, inset by a dot's radius at each end so that the first and last dots are not cut off.
    private struct RuleLine: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX + HeadingRule.dot / 2, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX - HeadingRule.dot / 2, y: rect.midY))
            }
        }
    }
}

/// The room between a heading's title and the line after it, and between the line and what ends the row (a date, a chevron): two spaces in the date's size.
struct HeadingGap: View {
    @Environment(\.typography) private var typography

    var body: some View { Text("  ").font(typography.font(.taskDate)) }
}

/// What a sidebar view says when it has nothing to show yet.
struct SidebarNotice: View {
    let title: String
    let text: String
    @Environment(\.typography) private var typography

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(typography.font(.heading(5)))
            Text(text).font(typography.font(.listDetail)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Text set as it is in a note, so that what the sidebar shows from notes looks like the notes: the role's size and weight, and the
/// editor's line height, exactly (SwiftUI's own line is a point taller than a font's metrics at some sizes, so room added to it is not).
struct NoteText: ViewModifier {
    var role = Typography.Role.body
    @Environment(\.typography) private var typography

    func body(content: Content) -> some View {
        content.font(typography.font(role)).lineHeight(.exact(points: typography.lineHeight(role))).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func noteText(_ role: Typography.Role = .body) -> some View { modifier(NoteText(role: role)) }
}

/// An item of a list, as the editor draws one: a bullet (the editor's dot, in its column) or a number, then the text, which wraps
/// under itself; `indent` columns in, as the editor indents. Items follow one another with no room between, as lines do.
struct SidebarListItem<Content: View>: View {
    enum Marker {
        case bullet
        case number(Int)
    }

    var marker = Marker.bullet
    var indent = 0
    @ViewBuilder let content: Content
    @Environment(\.typography) private var typography

    var body: some View {
        switch marker {
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                let d = typography.bulletDiameter
                Circle().fill(Color.primary).frame(width: d, height: d)
                    .frame(width: typography.listColumn)
                    // the dot's middle is level with the middle of the lower-case letters, as in the editor (`PreviewFragment.markerMidY`)
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + typography.size(.body) * 0.35 }
                content
            }
            .padding(.leading, CGFloat(indent) * typography.indentStep)
        case .number(let number):
            // the number starts left of where a bullet's dot does, and the text where a bullet's text does (`Typography.orderedTextOffset`)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("\(number).").noteText().foregroundStyle(.secondary).fixedSize()
                    .padding(.leading, typography.numberInset).padding(.trailing, typography.numberGap)
                    .frame(minWidth: typography.listColumn, alignment: .leading)
                content
            }
            .padding(.leading, CGFloat(indent) * typography.indentStep)
        }
    }
}

extension TasksModel {
    /// The text of a new reminder, for the field that edits it. It is the draft's own (`Draft.title`), not the line's, so that
    /// whichever way the line ends (Return, a click elsewhere, another line opening, the view going away) the model has it.
    func titleBinding(for draft: Draft) -> Binding<String> {
        Binding(get: { self.draftTitle(draft.id) }, set: { self.setDraftTitle($0, of: draft.id) })
    }
}

/// The chevron of anything that folds: down while it is open, turned to point right while it is folded. The colour is the caller's.
struct FoldChevron: View {
    let isFolded: Bool
    var size: CGFloat = 11
    var weight: Font.Weight = .semibold

    var body: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: size, weight: weight))
            .rotationEffect(.degrees(isFolded ? -90 : 0))
    }
}
