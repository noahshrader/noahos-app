import SwiftUI

/// Home on the Mac, in the place of the note list and the note (`WorkspaceStore.showHome`): the greeting with the day and the Timeline's dots under it, and under them the goals check's briefing (`HomeDashboard`), in one column that scrolls,
/// centered at `HomeLayout.maxWidth` in the room it has.
struct HomePage: View {
    @Environment(WorkspaceStore.self) private var store
    /// The room between the column and the sidebars on either side: more than the sidebars' own insets, since the page is the one to read.
    private static let sideInset: CGFloat = 36

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // The greeting's line is the sidebar header's (its title and buttons), so the two stand level across the window.
                GreetingBanner(topInset: WindowLayout.sidebarHeaderTop, lineHeight: HeaderIcon.boxSide, timeline: store.state.timeline)
                HomeDashboard(content: store.goalsContent, progressNote: store.state.goals.progressNote)
            }
            .frame(maxWidth: HomeLayout.maxWidth)
            .padding(.horizontal, Self.sideInset)
            .padding(.bottom, HomeLayout.sectionGap)
            .frame(maxWidth: .infinity)      // centered, in the room the column has
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }
}
