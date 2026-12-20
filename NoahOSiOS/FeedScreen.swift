import SwiftUI

/// The summaries of the person's resources, a topic at a time: the Mac's own `FeedPage`, with the topics in a select above the tab bar. A
/// `[[link]]` in a summary opens its note in Notes. Each section of a summary rolls up over an outlined card (`PageSectionStyle`).
struct FeedScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @AppStorage("feedTopic") private var storedTopic = ""
    @State private var collapsed = CollapsedSections.load(.feed)

    var body: some View {
        let topics = vault.feedTopics
        let topic = topics.first { $0.name == storedTopic } ?? topics.first      // the overview first, as the Mac's tabs have it
        NavigationStack {
            Group {
                if vault.url == nil {
                    NeedsVault()
                } else {
                    ScrollView {
                        FeedPage(topic: topic, text: topic.flatMap { vault.index.texts[$0.noteID] }, folder: vault.state.feed.folder) { target, _ in
                            if let id = vault.follow(target: target, fromFolder: vault.state.feed.folder) { navigation.show(id, in: vault) }
                        }
                        .environment(\.pageSectionStyle, .outlinedCards(page: topic?.name ?? "", collapsed: $collapsed))
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .onChange(of: collapsed) { collapsed.save() }
                    .id(topic?.name)   // each topic starts at its top
                    .refreshable { vault.rescan() }
                    .navigationTitle(topic?.name ?? RightSidebarTab.feed.title)
                }
            }
            .phoneSelect(topic.map { PhoneSelect(label: "Topic", options: topics.map(\.name), selection: $0.name) { storedTopic = $0 } })
            .toolbar { SearchToolbarItem() }
        }
    }
}
