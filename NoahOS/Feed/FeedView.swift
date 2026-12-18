import SwiftUI

/// The Feed, in the right sidebar: the summaries of the person's resources, a topic at a time. Each topic is a tab, and shows the
/// summary note of that name (`<Topic> Summary`) in the feed's folder, which an agent keeps up to date. Nothing is written here;
/// a `[[link]]` in a summary opens its note.
struct FeedView: View {
    @Environment(VaultStore.self) private var store
    @AppStorage(WindowLayout.feedTopic) private var storedTopic = ""

    var body: some View {
        let topics = store.feedTopics
        let topic = topics.first { $0.name == storedTopic } ?? topics.first
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SidebarTitle(title: topic?.name ?? RightSidebarTab.feed.title)
                FeedPage(topic: topic, text: topic.flatMap { store.index.texts[$0.noteID] }, folder: store.state.feed.folder) { target, heading in
                    if let topic { store.follow(target: target, heading: heading, fromFolder: store.state.feed.folder, noteID: topic.noteID) }
                }
            }
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, 24)
        }
        .id(topic?.name)   // each topic starts at its top
        .sidebarTabs(topics.map { .init(id: $0.name, title: $0.name) }, selection: Binding(get: { topic?.name }, set: { storedTopic = $0 ?? "" }))
    }
}
