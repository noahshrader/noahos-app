import SwiftUI

/// The weekly goals check's results, read from its note in the vault: the Mac's own `GoalsPage`. Nothing is written.
struct GoalsScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        NavigationStack {
            Group {
                if vault.url == nil {
                    NeedsVault()
                } else {
                    ScrollView {
                        GoalsPage(content: vault.goalsContent, progressNote: vault.state.goals.progressNote)
                            .padding(.horizontal)
                            .padding(.bottom, 24)
                    }
                    .refreshable { vault.rescan() }
                }
            }
            .phoneTabBar()
            .navigationTitle(RightSidebarTab.goals.title)
        }
    }
}
