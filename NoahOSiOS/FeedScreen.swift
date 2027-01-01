import SwiftUI

/// The summaries of the person's resources, read as the Inbox's notes are (and as the Mac's Feed is): a list of the topics, and the summary of the one tapped (`FeedPage`, the Mac's own), in two
/// columns on an iPad and a stack of screens on an iPhone (`showingDetail`, as in `FolderTab`). It is in More (`MoreScreen`, chosen in its menu). A `[[link]]` in a summary opens its note in
/// Notes. Each section of a summary rolls up over an outlined card (`PageSectionStyle`). Nothing is written here.
struct FeedScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(PhoneNavigation.self) private var navigation
    @Environment(CareerFeed.self) private var career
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
            let showsCareer = workspace.state.career.enabled
            NavigationSplitView(preferredCompactColumn: $column) {
                topicList(topics, showsCareer: showsCareer)
            } detail: {
                if showsCareer && topic == Feed.careerTag { careerReader } else { reader(of: topics.first { $0.name == topic }) }
            }
            .showingDetail(of: $topic, in: $column, otherwise: .sidebar)
            .paperPage()
            .task(id: topics.map(\.name)) {      // two columns have a summary shown from the start; a stack shows the list
                if sizeClass == .regular, topics.first(where: { $0.name == topic }) == nil, !(showsCareer && topic == Feed.careerTag) {
                    topic = showsCareer && storedTopic == Feed.careerTag ? Feed.careerTag : Feed.topic(named: storedTopic, in: topics)?.name
                }
            }
            .task(id: showsCareer) { career.refreshStatus() }      // the badge, read again when Career Discovery is turned on
            #if DEBUG
            .task { if CommandLine.arguments.contains("-devCareerOpen") { topic = Feed.careerTag } }      // as if its row were tapped, for the simulator
            #endif
            .onReceive(NotificationCenter.default.publisher(for: PlatformApp.didBecomeActive)) { _ in career.refreshStatus() }
            .onChange(of: topic) { if let topic { storedTopic = topic } }
        }
    }

    /// A row for each topic, as the notes of a folder have: its name, and under it the date its summary was last changed. Choosing one opens its summary and leaves no row chosen (a chosen
    /// row hides the rules above and below it), as a note's row does (`Binding.opening`).
    private func topicList(_ topics: [FeedTopic], showsCareer: Bool) -> some View {
        List(selection: .opening { topic = $0 }) {
            if showsCareer {      // two sections under headings, as the Mac's list has
                Section {
                    CareerFeedRow(feed: career).tag(Feed.careerTag).ruledRow(endsSection: true).paperRow()
                } header: { sectionHeading(Feed.careerSection) }
                Section { topicRows(topics) } header: { sectionHeading(Feed.topicsSection) }
            } else {
                topicRows(topics)
            }
        }
        .listStyle(.plain)
        .paperPage()
        .contentMargins(.bottom, PhoneLayout.sectionGap, for: .scrollContent)      // the last row does not butt up against the tab bar
        .listSectionSpacing(.custom(HeadingRowRoom.afterSection))      // the room above a heading that every list and page of the phone leaves
        .navigationTitle(RightSidebarTab.feed.title)
        .toolbar { SearchToolbarItem() }
        .overlay {
            if topics.isEmpty && !showsCareer && !workspace.isIndexing {
                EmptyState("No Summaries Yet", systemImage: RightSidebarTab.feed.symbol) {
                    Text("Each topic is a folder in “\(workspace.state.feed.folder)” with a note of its own called “<Topic> Summary”. They are listed here once there are some.")
                }
            }
        }
    }

    /// A row for each topic, as the notes of a folder have: its name, and under it the date its summary was last changed.
    @ViewBuilder private func topicRows(_ topics: [FeedTopic]) -> some View {
        ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
            FeedTopicRow(name: topic.name, date: workspace.index.notesByID[topic.noteID]?.modified)
                .tag(topic.name)
                .ruledRow(endsSection: index == topics.count - 1)
                .paperRow()
        }
    }

    /// A section's heading, as a list's are (not one that rolls up).
    private func sectionHeading(_ title: String) -> some View {
        FoldableHeader(name: title, isCollapsed: false, canFold: false, tap: {}, fold: {}) { Text(title).sidebarHeadingFont().foregroundStyle(Color.primary) }
    }

    /// Career Discovery's page, the cards in one column.
    private var careerReader: some View {
        ScrollView {
            CareerPage(feed: career)
                .padding(.horizontal)
                .padding(.bottom, SectionCard.gap)
        }
        .paperPage()
        .navigationTitle(Feed.careerTitle)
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
