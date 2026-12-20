import SwiftUI

/// Home, where the app opens: the weekly goals check's results, read from its note in the vault (the Mac's own `GoalsPage`), all of it in
/// one scroll, under a greeting, each section a heading that rolls up over a card (`PageSectionStyle`). Nothing is written.
struct HomeScreen: View {
    @Environment(PhoneVault.self) private var vault
    @State private var collapsed = CollapsedSections.load(.goals)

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
                                .environment(\.pageSectionStyle, .outlinedCards(page: "Goals", collapsed: $collapsed))
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .onChange(of: collapsed) { collapsed.save() }
                    .refreshable { vault.rescan() }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
            .toolbar { SearchToolbarItem() }
        }
    }
}
