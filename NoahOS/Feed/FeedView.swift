import SwiftUI

/// The Feed, in the right sidebar: the summaries of the person's resources, a topic at a time. Each topic is a tab, and shows the
/// summary note of that name (`<Topic> Summary`) in the feed's folder, which an agent keeps up to date. Nothing is written here;
/// a `[[link]]` in a summary opens its note.
struct FeedView: View {
    @Environment(WorkspaceStore.self) private var store
    @AppStorage(WindowLayout.feedTopic) private var storedTopic = ""

    var body: some View {
        let topics = store.feedTopics
        let topic = topics.first { $0.name == storedTopic } ?? topics.first
        ScrollView {
            FeedPage(topic: topic, text: topic.flatMap { store.index.texts[$0.noteID] }, folder: store.state.feed.folder) { target, heading in
                if let topic { store.followLink(target: target, heading: heading, fromFolder: store.state.feed.folder) }
            }
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, SectionCard.gap)
        }
        .id(topic?.name)   // each topic starts at its top
        .sidebarTabs(title: RightSidebarTab.feed.title, topics.map { .init(id: $0.name, title: $0.name) }, selection: Binding(get: { topic?.name }, set: { storedTopic = $0 ?? "" }))
    }
}
