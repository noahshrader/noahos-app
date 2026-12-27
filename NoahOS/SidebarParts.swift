import SwiftUI

/// What only the Mac's right sidebar needs of its own: the tabs at the top of a view (the pieces all the views are made of are in
/// `SidebarComponents`).

/// A row of tabs at the top of a sidebar view, to choose one of its topics or sections. It scrolls sideways where there are more than
/// fit (the Feed has a tab for each topic) and keeps the chosen one in view. The system's segmented control cannot do that: it neither
/// scrolls nor shows a choice made off to the side, and its tabs did not fit even four at the column's usual width.
struct SidebarTabs<ID: Hashable>: View {
    struct Item: Identifiable {
        let id: ID
        let title: String
    }

    let items: [Item]
    @Binding var selection: ID?
    @Environment(\.typography) private var typography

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
    }

    private func reveal(_ id: ID?, with proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated { withAnimation(WindowLayout.animation) { proxy.scrollTo(id, anchor: .center) } } else { proxy.scrollTo(id, anchor: .center) }
    }
}

extension View {
    /// Pins `heading` under the window's top strip, over the strip's fade made as tall as the strip, the heading and the room under it (`RightSidebarView.contentGap`): what scrolls up
    /// passes under all of it, blurred and faded more the higher it goes, and what scrolls starts below it, where the fade has gone. `onHeight` is told how tall they are together, for what
    /// is not a scroll view of SwiftUI's own (the Scratchpad's text view) to start below.
    func pinnedHeading<Heading: View>(onHeight: @escaping (CGFloat) -> Void = { _ in }, @ViewBuilder _ heading: () -> Heading) -> some View {
        let heading = heading()
        return safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: WindowLayout.topStripHeight)
                heading
                Color.clear.frame(height: RightSidebarView.contentGap)
            }
            .background { TopStripFade(height: nil) }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: onHeight)
        }
    }

    /// Pins the tab's title and, under it, `items` as tabs (`pinnedHeading`); with no items, only the title. The room under the tabs is that of every tab's title to its content
    /// (`RightSidebarView.contentGap`); from the title to the tabs it is half of that.
    func sidebarTabs<ID: Hashable>(title: String, _ items: [SidebarTabs<ID>.Item], selection: Binding<ID?>) -> some View {
        pinnedHeading {
            VStack(alignment: .leading, spacing: RightSidebarView.contentGap / 2) {      // the tabs belong to the title: half the room a title leaves before its content
                RightSidebarTitle(title: title).padding(.horizontal, RightSidebarView.contentInset)
                if !items.isEmpty { SidebarTabs(items: items, selection: selection) }
            }
        }
    }
}
