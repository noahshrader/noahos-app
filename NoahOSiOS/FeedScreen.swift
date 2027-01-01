import SwiftUI

/// The summaries of the person's resources, read as the Inbox's notes are (and as the Mac's Feed is): a list of the topics, and the summary of the one tapped (`FeedPage`, the Mac's own), in two
/// columns on an iPad and a stack of screens on an iPhone (`showingDetail`, as in `FolderTab`). It is in More (`MoreScreen`, chosen in its menu). A `[[link]]` in a summary opens its note in
/// Notes. Each section of a summary rolls up over an outlined card (`PageSectionStyle`). Nothing is written here.
struct FeedScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(PhoneNavigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The topic last opened, which an iPad opens on, as the Mac does.
    @AppStorage("feedTopic") private var storedTopic = ""
    /// The topic open: on an iPhone, the one whose summary is on the screen.
    @State private var topic: String?
    @State private var column = NavigationSplitViewColumn.sidebar
    @State private var collapsed = CollapsedSections.load(.feed)

    var body: some View {
        if workspace.workspaceURL == nil {
            NavigationStack { NeedsWorkspace() }
        } else {
            let topics = workspace.feedTopics
            NavigationSplitView(preferredCompactColumn: $column) {
                topicList(topics)
            } detail: {
                reader(of: topics.first { $0.name == topic })
            }
            .showingDetail(of: $topic, in: $column, otherwise: .sidebar)
            .paperPage()
            .task(id: topics.map(\.name)) {      // two columns have a summary shown from the start; a stack shows the list
                if sizeClass == .regular, topics.first(where: { $0.name == topic }) == nil { topic = Feed.topic(named: storedTopic, in: topics)?.name }
            }
            .onChange(of: topic) { if let topic { storedTopic = topic } }
        }
    }

    /// A row for each topic, as the notes of a folder have: its name, and under it the date its summary was last changed. Choosing one opens its summary and leaves no row chosen (a chosen
    /// row hides the rules above and below it), as a note's row does (`Binding.opening`).
    private func topicList(_ topics: [FeedTopic]) -> some View {
        List(selection: .opening { topic = $0 }) {
            ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
                FeedTopicRow(name: topic.name, date: workspace.index.notesByID[topic.noteID]?.modified)
                    .tag(topic.name)
                    .ruledRow(endsSection: index == topics.count - 1)
                    .paperRow()
            }
        }
        .listStyle(.plain)
        .paperPage()
        .contentMargins(.bottom, PhoneLayout.sectionGap, for: .scrollContent)      // the last row does not butt up against the tab bar
        .navigationTitle(RightSidebarTab.feed.title)
        .toolbar { SearchToolbarItem() }
        .overlay {
            if topics.isEmpty && !workspace.isIndexing {
                EmptyState("No Summaries Yet", systemImage: RightSidebarTab.feed.symbol) {
                    Text("Each topic is a folder in “\(workspace.state.feed.folder)” with a note of its own called “<Topic> Summary”. They are listed here once there are some.")
                }
            }
        }
    }

    @ViewBuilder private func reader(of topic: FeedTopic?) -> some View {
        if let topic {
            ScrollView {
                FeedPage(topic: topic, text: workspace.index.texts[topic.noteID], folder: workspace.state.feed.folder) { target, _ in
                    if let id = workspace.follow(target: target, fromFolder: workspace.state.feed.folder) { navigation.show(id, in: workspace) }
                }
                .environment(\.pageSectionStyle, .outlinedCards(page: topic.name, collapsed: $collapsed))
                .padding(.horizontal)
                .padding(.bottom, SectionCard.gap)
            }
            .onChange(of: collapsed) { collapsed.save() }
            .id(topic.name)      // each topic starts at its top
            .paperPage()
            .navigationTitle(topic.name)
        } else {
            EmptyState("No Topic Selected", systemImage: RightSidebarTab.feed.symbol).paperPage()
        }
    }
}

/// A topic in the list: its name in the headline type, as a note's title is, and the date its summary was last changed under it.
private struct FeedTopicRow: View {
    @Environment(\.typography) private var typography
    let name: String
    let date: Date?

    var body: some View {
        VStack(alignment: .leading) {
            Text(name).themedFont(.headline).lineLimit(1)
            if let date { Text(date, format: Date.FormatStyle.noteDay).rowDetailStyle(typography).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
