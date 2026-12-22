import SwiftUI

/// The pieces Tasks, Goals and the Feed are made of on every screen they are shown on, so that they look alike and look like notes.

/// A section's heading in the right sidebar: its title, a note beside it, a line across the rest of the row and, when there is something under it, a chevron at the far right that rolls it up.
struct SidebarHeading: View {
    let title: String
    var detail: String?
    var color = Color.primary
    /// Whether the section is rolled up and what rolls it up or opens it, for a heading that has something under it: a chevron at the far right does
    /// it, and so does a click on the heading. Nil for one with nothing to roll up, which has no chevron.
    var fold: Fold?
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
        let gap = Text("  ").font(typography.font(.taskDate))      // the room between the title and its date
        return HStack(spacing: 0) {
            Text("\(Text(title).font(typography.font(.heading(5))).foregroundStyle(color))\(Text(detail.map { "  \($0)" } ?? "").font(typography.font(.taskDate)).foregroundStyle(.secondary))")
                .lineLimit(1).fixedSize().layoutPriority(1)   // the line takes what is left, not the title's room
            gap
            Rectangle().fill(.separator).frame(maxWidth: .infinity).frame(height: 1)
            if let fold {
                gap
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(fold.isCollapsed ? -90 : 0))
            }
        }
        .contentShape(Rectangle())
    }
}

/// A group of related lines on a faint panel, as a code block's box is in a note.
struct SidebarCard: ViewModifier {
    @Environment(\.typography) private var typography

    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: typography.codeBlockRadius).fill(Color.primary.opacity(0.05)))
    }
}

extension View {
    func sidebarCard() -> some View { modifier(SidebarCard()) }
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

/// Text set as it is in a note, so that what the sidebar shows from notes looks like the notes: the body size and the editor's line height.
struct NoteText: ViewModifier {
    @Environment(\.typography) private var typography

    func body(content: Content) -> some View {
        content.font(typography.font(.body)).lineSpacing(typography.lineSpacing(.body)).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func noteText() -> some View { modifier(NoteText()) }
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
