import SwiftUI

/// The pieces the right sidebar's views are made of, so that Tasks, Goals and the Feed look alike.

/// A section's heading in the right sidebar: its title, a note beside it, and a rule across the rest of the row.
struct SidebarHeading: View {
    let title: String
    var detail: String?
    var color = Color.primary
    @Environment(\.typography) private var typography

    var body: some View {
        HStack(spacing: 8) {
            Text("\(Text(title).font(typography.font(.heading(5))).foregroundStyle(color))\(Text(detail.map { "  \($0)" } ?? "").font(typography.font(.taskDate)).foregroundStyle(.secondary))")
                .lineLimit(1).fixedSize().layoutPriority(1)   // the rule takes what is left, not the title's room
            Rectangle().fill(.separator).frame(maxWidth: .infinity).frame(height: 1)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// A row of tabs at the top of a sidebar view, to choose one of its topics or sections. It scrolls sideways where there are more than
/// fit (the Feed has a tab for each topic) and keeps the chosen one in view. The system's segmented control cannot do that: it neither
/// scrolls nor shows a choice made off to the side, and its tabs did not fit even the Goals view's four at the column's usual width.
struct SidebarTabs<ID: Hashable>: View {
    struct Item: Identifiable {
        let id: ID
        let title: String
    }

    let items: [Item]
    @Binding var selection: ID?
    @Environment(\.typography) private var typography

    fileprivate static var verticalPadding: CGFloat { 8 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        let isSelected = item.id == selection
                        Button { selection = item.id } label: {
                            Text(item.title)
                                .font(typography.font(.listDetail).weight(.semibold))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 5)
                                .background { if isSelected { HeaderIcon.highlight } }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, RightSidebarView.contentInset - 7)   // the first tab's text lines up with the content under it
            }
            .onAppear { reveal(selection, with: proxy, animated: false) }
            .onChange(of: selection) { _, chosen in reveal(chosen, with: proxy, animated: true) }
        }
        .padding(.vertical, Self.verticalPadding)
    }

    private func reveal(_ id: ID?, with proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated { withAnimation(WindowLayout.animation) { proxy.scrollTo(id, anchor: .center) } } else { proxy.scrollTo(id, anchor: .center) }
    }
}

extension View {
    /// Pins `items` as tabs at the top of a scrolling view, below the window's top strip; with none, only the room for the strip, so
    /// that what scrolls starts below it all the same.
    func sidebarTabs<ID: Hashable>(_ items: [SidebarTabs<ID>.Item], selection: Binding<ID?>) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if items.isEmpty {
                Color.clear.frame(height: WindowLayout.topStripHeight)
            } else {
                SidebarTabs(items: items, selection: selection).padding(.top, WindowLayout.topStripHeight - SidebarTabs<ID>.verticalPadding)
            }
        }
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
                Circle().fill(Color(nsColor: .labelColor)).frame(width: d, height: d)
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
