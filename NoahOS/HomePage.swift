import SwiftUI

/// Home on the Mac, in the place of the note list and the note (`WorkspaceStore.showHome`): the greeting with the day and the Timeline's dots under it, and under them the goals check's briefing (`HomeDashboard`), in one column that scrolls,
/// centered at `HomeLayout.maxWidth` in the room it has.
struct HomePage: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // The greeting's line is the sidebar header's (its title and buttons), so the two stand level across the window.
                GreetingBanner(topInset: WindowLayout.sidebarHeaderTop, lineHeight: HeaderIcon.boxSide, timeline: store.state.timeline)
                HomeDashboard(content: store.goalsContent, progressNote: store.state.goals.progressNote)
            }
            .pageColumn()
            .padding(.bottom, HomeLayout.sideInsetMac)
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }
}

extension View {
    /// The column of a Mac page (Home, the Feed): centered at `HomeLayout.maxWidth`, with `HomeLayout.sideInsetMac` at either side, in the room the page has (`HomeLayout.columnLeft`).
    func pageColumn() -> some View {
        frame(maxWidth: HomeLayout.maxWidth, alignment: .leading)
            .padding(.horizontal, HomeLayout.sideInsetMac)
            .frame(maxWidth: .infinity)
    }
}
