import SwiftUI

/// The summaries of the person's resources, a topic at a time: the Mac's own `FeedPage`, with the topics in a select above the tab bar. It is in More
/// (`MoreScreen`, chosen in its menu). A `[[link]]` in a summary opens its note in Notes. Each section of a summary rolls up over an outlined card (`PageSectionStyle`).
struct FeedScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(PhoneNavigation.self) private var navigation
    @AppStorage("feedTopic") private var storedTopic = ""
    @State private var collapsed = CollapsedSections.load(.feed)

    var body: some View {
        let topics = workspace.feedTopics
        let topic = topics.first { $0.name == storedTopic } ?? topics.first
        ScrollView {
            FeedPage(topic: topic, text: topic.flatMap { workspace.index.texts[$0.noteID] }, folder: workspace.state.feed.folder) { target, _ in
                if let id = workspace.follow(target: target, fromFolder: workspace.state.feed.folder) { navigation.show(id, in: workspace) }
            }
            .environment(\.pageSectionStyle, .outlinedCards(page: topic?.name ?? "", collapsed: $collapsed))
            .padding(.horizontal)
            .padding(.bottom, SectionCard.gap)
        }
        .onChange(of: collapsed) { collapsed.save() }
        .id(topic?.name)   // each topic starts at its top
        .paperPage()
        .navigationTitle(topic?.name ?? RightSidebarTab.feed.title)
        .phoneSelect(topic.map { PhoneSelect(label: "Topic", options: topics.map(\.name), selection: $0.name) { storedTopic = $0 } })
        .toolbar { SearchToolbarItem() }
    }
}
