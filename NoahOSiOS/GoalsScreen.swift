import SwiftUI

/// The weekly goals check's results, read from its note in the vault: the Mac's own `GoalsPage`, all of it in one scroll, under the
/// year's name. Nothing is written.
struct GoalsScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        NavigationStack {
            Group {
                if vault.url == nil {
                    NeedsVault()
                } else {
                    let content = vault.goalsContent
                    ScrollView {
                        GoalsPage(content: content, progressNote: vault.state.goals.progressNote, feedStyle: true)
                            .padding(.horizontal)
                            .padding(.bottom, 24)
                    }
                    .refreshable { vault.rescan() }
                    .navigationTitle(GoalsPage.title(of: content))
                }
            }
            .phoneTabBar()
        }
    }
}
