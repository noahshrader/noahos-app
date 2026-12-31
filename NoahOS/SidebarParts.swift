import SwiftUI

/// What only the Mac's right sidebar needs of its own (the pieces all the views are made of are in `SidebarComponents`).

/// A row of tabs, to choose one of a page's topics or sections. It scrolls sideways where there are more than
/// fit (the Feed has a tab for each topic) and keeps the chosen one in view. The system's segmented control cannot do that: it neither
/// scrolls nor shows a choice made off to the side, and its tabs did not fit even four at the column's usual width.
struct SidebarTabs<ID: Hashable>: View {
    struct Item: Identifiable {
        let id: ID
        let title: String
    }

    let items: [Item]
    @Binding var selection: ID?
    /// From the row's left edge to the first tab's text, which lines up with what is under the tabs: the right sidebar's content inset, or, on a page that sets its own column, where that is.
    var leadingInset: CGFloat = RightSidebarView.contentInset
    @Environment(\.typography) private var typography

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        let isSelected = item.id == selection
                        Button { selection = item.id } label: {
                            Text(item.title)
                                .font(typography.font(.listDetail, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, Self.tabInset).padding(.vertical, 5)
                                .background { if isSelected { HeaderIcon.highlight } }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, leadingInset - Self.tabInset)   // the first tab's text lines up with the content under it
            }
            .onAppear { reveal(selection, with: proxy, animated: false) }
            .onChange(of: selection) { _, chosen in reveal(chosen, with: proxy, animated: true) }
        }
    }

    /// The room round a tab's text, inside its highlight.
    private static var tabInset: CGFloat { 7 }

    private func reveal(_ id: ID?, with proxy: ScrollViewProxy, animated: Bool) {
        guard let id else { return }
        if animated { withAnimation(WindowLayout.animation) { proxy.scrollTo(id, anchor: .center) } } else { proxy.scrollTo(id, anchor: .center) }
    }
}

extension View {
    /// Starts what scrolls on the line the sidebar's header ("NoahOS") is on, below the window's top strip and its room under it (`WindowLayout.sidebarHeaderTop`), over a fade as tall as both: what
    /// scrolls up passes under the strip and the header laid over it, blurred and faded more the higher it goes.
    func belowTopStrip() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: WindowLayout.topStripHeight + WindowLayout.sidebarHeaderTop)
                .background { TopStripFade(height: nil) }
        }
    }
}
