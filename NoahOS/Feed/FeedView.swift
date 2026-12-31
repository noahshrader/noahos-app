import SwiftUI

/// The Feed on the Mac, a page of its own in the place of the note list and the note, chosen in the sidebar between the planner and the inbox (`WorkspaceStore.showFeed`), as Home is: the
/// title at the top, level with the sidebar's header, and under it a tab for each topic, then the summary of the topic chosen, in one column that scrolls, centered at `HomeLayout.maxWidth` in the room it
/// has (`pageColumn`). The topics are the summaries of the person's resources: each shows the summary note of that name (`<Topic> Summary`) in the feed's folder, which an agent keeps up to date. Nothing is written
/// here; a `[[link]]` in a summary opens its note.
struct FeedView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.typography) private var typography
    @AppStorage(WindowLayout.feedTopic) private var storedTopic = ""

    /// The room from the title to the tabs, and from the tabs to the summary.
    private static let titleGap: CGFloat = 16, tabsGap: CGFloat = 20

    /// The width the page is given, which the tabs' first text starts at the column's left edge from.
    @State private var pageWidth: CGFloat = 0

    var body: some View {
        let topics = store.feedTopics
        let topic = topics.first { $0.name == storedTopic } ?? topics.first
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // The title's line is the sidebar header's, as Home's greeting is.
                Text(RightSidebarTab.feed.title)
                    .font(typography.font(.heading(1)))
                    .accessibilityAddTraits(.isHeader)
                    .frame(height: HeaderIcon.boxSide)
                    .padding(.top, WindowLayout.sidebarHeaderTop)
                    .pageColumn()
                // Out of the column, so that the tabs run on to the page's right edge, as if they continued past it.
                if !topics.isEmpty {
                    SidebarTabs(items: topics.map { .init(id: $0.name, title: $0.name) }, selection: Binding(get: { topic?.name }, set: { storedTopic = $0 ?? "" }), leadingInset: HomeLayout.columnLeft(inPageOf: pageWidth))
                        .padding(.top, Self.titleGap)
                }
                FeedPage(topic: topic, text: topic.flatMap { store.index.texts[$0.noteID] }, folder: store.state.feed.folder) { target, heading in
                    if topic != nil { store.followLink(target: target, heading: heading, fromFolder: store.state.feed.folder) }
                }
                .id(topic?.name)   // each topic starts at its top
                .padding(.top, Self.tabsGap)
                .pageColumn()
                .padding(.bottom, HomeLayout.sideInsetMac)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }
}
