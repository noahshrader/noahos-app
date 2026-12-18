import SwiftUI

/// The summaries of the person's resources, a topic at a time: the Mac's own `FeedPage`, with the topics in a select above the bar's icons. A
/// `[[link]]` in a summary opens its note in Notes.
struct FeedScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @AppStorage("feedTopic") private var storedTopic = ""

    /// The topics as the select above the bar's icons: the overview first, as the Mac's tabs have it.
    private var select: PhoneSelect? {
        let topics = vault.feedTopics
        guard let current = topics.first(where: { $0.name == storedTopic }) ?? topics.first else { return nil }
        return PhoneSelect(options: topics.map(\.name), selection: current.name) { storedTopic = $0 }
    }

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
                            if vault.follow(target: target, fromFolder: vault.state.feed.folder) { navigation.place = .notes }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .id(topic?.name)   // each topic starts at its top
                    .refreshable { vault.rescan() }
                    .navigationTitle(topic?.name ?? RightSidebarTab.feed.title)
                }
            }
            .phoneTabBar(select: select)
        }
    }
}
