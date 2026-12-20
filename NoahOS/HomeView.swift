import SwiftUI

/// Home: one page in the place of the note list and the note. It shows the weekly goals check's results (`GoalsPage`) under a greeting.
struct HomeView: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner()
                GoalsPage(content: store.goalsContent, progressNote: store.state.goals.progressNote)
            }
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, 24)
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }
}
