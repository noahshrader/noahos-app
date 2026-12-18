import SwiftUI

/// The weekly goals check's results, read from its note in the vault: the Mac's own `GoalsPage`, a section at a time as the Feed shows a
/// topic at a time, with the sections in a menu under the title. Nothing is written.
struct GoalsScreen: View {
    @Environment(PhoneVault.self) private var vault
    @AppStorage("goalsSection") private var storedSection = ""

    var body: some View {
        NavigationStack {
            Group {
                if vault.url == nil {
                    NeedsVault()
                } else {
                    let content = vault.goalsContent
                    let sections = GoalsPage.sections(of: content)
                    let section = sections.first { $0.title == storedSection } ?? sections.first
                    ScrollView {
                        GoalsPage(content: content, progressNote: vault.state.goals.progressNote, only: section)
                            .padding(.horizontal)
                            .padding(.bottom, 24)
                    }
                    .id(section)   // each section starts at its top
                    .refreshable { vault.rescan() }
                    .navigationTitle(section?.title ?? RightSidebarTab.goals.title)
                    .toolbarTitleMenu {
                        ForEach(sections, id: \.self) { section in Button(section.title) { storedSection = section.title } }
                    }
                }
            }
            .phoneTabBar()
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
