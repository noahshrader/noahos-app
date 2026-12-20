import SwiftUI

/// Home, where the app opens: the weekly goals check's results, read from its note in the vault (the Mac's own `GoalsPage`), all of it in
/// one scroll, under a greeting, each section a card with its title inside it (`PageSectionStyle.titledCards`). Nothing is written.
struct HomeScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        NavigationStack {
            Group {
                if vault.url == nil {
                    NeedsVault()
                } else {
                    let content = vault.goalsContent
                    ScrollView {
                        VStack(spacing: 0) {
                            GreetingBanner()
                            GoalsPage(content: content, progressNote: vault.state.goals.progressNote)
                                .environment(\.pageSectionStyle, .titledCards)
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .refreshable { vault.rescan() }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
            .toolbar { SearchToolbarItem() }
        }
    }
}
