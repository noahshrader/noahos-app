import SwiftUI

/// The summaries of the person's resources, a topic at a time: the Mac's own `FeedPage`, with the topics in a menu under the title. A
/// `[[link]]` in a summary opens its note in Notes.
struct FeedScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @AppStorage("feedTopic") private var storedTopic = ""

    var body: some View {
        NavigationStack {
            Group {
                if vault.url == nil {
                    NeedsVault()
                } else {
                    let topics = vault.feedTopics
                    let topic = topics.first { $0.name == storedTopic } ?? topics.first
                    ScrollView {
                        FeedPage(topic: topic, text: topic.flatMap { vault.index.texts[$0.noteID] }, folder: vault.state.feed.folder) { target, _ in
                            if vault.follow(target: target, fromFolder: vault.state.feed.folder) { navigation.place = .notes; navigation.searchShown = false }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .id(topic?.name)   // each topic starts at its top
                    .refreshable { vault.rescan() }
                    .navigationTitle(topic?.name ?? RightSidebarTab.feed.title)
                    .toolbarTitleMenu {
                        ForEach(topics) { topic in Button(topic.name) { storedTopic = topic.name } }
                    }
                }
            }
            .phoneTabBar()
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
