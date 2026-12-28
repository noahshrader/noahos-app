import SwiftUI

/// Home: the greeting, and under it the goals check's briefing (`HomeDashboard`, the Mac's Home too), one column that scrolls, with the margins the Notes list gives its cards. Nothing
/// is written.
struct HomeScreen: View {
    @Environment(PhoneVault.self) private var vault
    #if DEBUG
    @State private var debugPosition = ScrollPosition()
    #endif

    var body: some View {
        NavigationStack {
            if vault.vaultURL == nil { NeedsVault() } else { page }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner()
                HomeDashboard(content: vault.goalsContent, progressNote: vault.state.goals.progressNote)
                    .padding(.horizontal, SectionCard.inset)
            }
            .padding(.bottom, HomeLayout.sectionGap)
        }
        #if DEBUG
        .scrollPosition($debugPosition)
        .task {      // `-devScroll <points>`: down by that much once the vault is read, for a screenshot of what is below (Debug builds only)
            guard let points = LaunchArguments.value(after: "-devScroll").flatMap(Double.init) else { return }
            try? await Task.sleep(for: .seconds(2))
            debugPosition.scrollTo(y: points)
        }
        #endif
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SearchToolbarItem() }
    }
}
