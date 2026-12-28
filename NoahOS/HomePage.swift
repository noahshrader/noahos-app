import SwiftUI

/// Home on the Mac, in the place of the note list and the note (`VaultStore.showHome`): the greeting, and under it the goals check's briefing (`HomeDashboard`), in one column that scrolls,
/// centered at `HomeLayout.maxWidth` in the room it has.
struct HomePage: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner { store.openDailyNote() }      // made from the template if it is not there yet, as ⌘D does
                HomeDashboard(content: store.goalsContent, progressNote: store.state.goals.progressNote)
            }
            .frame(maxWidth: HomeLayout.maxWidth)
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, HomeLayout.sectionGap)
            .frame(maxWidth: .infinity)      // centered, in the room the column has
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }
}
