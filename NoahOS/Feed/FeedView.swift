import SwiftUI

// The Feed on the Mac, read as the inbox is: a column of the topics beside one that shows the chosen topic's summary, in the note panel's two columns (`NotePanel`), chosen in the sidebar
// between the planner and the inbox (`WorkspaceStore.showFeed`). The topics are the summaries of the person's resources: each is the summary note of that name (`<Topic> Summary`) in the
// feed's folder, which an agent keeps up to date. Nothing is written here, so the summary has no toolbar over it; a `[[link]]` in it opens its note.

/// The topics, as the note list has its notes: a row for each, its name, and under it the date its summary was last changed. The chosen one is remembered (`WindowLayout.feedTopic`), and until one is
/// chosen it is the first.
struct FeedTopicList: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.typography) private var typography
    @AppStorage(WindowLayout.feedTopic) private var storedTopic = ""
    /// Whether the chosen row is in the accent: while the window is in front (`NoteSelectionWatch`), as the note list's is; in gray otherwise.
    @State private var isAccented = true

    var body: some View {
        let topics = store.feedTopics
        let chosen = FeedTopicChoice.topic(named: storedTopic, in: topics)?.name
        List(selection: Binding(get: { chosen }, set: { storedTopic = $0 ?? storedTopic })) {
            ForEach(topics) { topic in
                if let note = store.index.notesByID[topic.noteID] {
                    let selected = topic.name == chosen
                    NoteRow(model: NoteRowModel(content: store.rowContent(of: note), date: note.modified, showsFolder: false, typography: typography, onAccent: selected && isAccented, isSelected: selected, title: topic.name))
                        .equatable()
                        .listRowInsets(NoteRow.insets)
                        .listRowSeparator(.hidden)
                        .tag(topic.name)
                }
            }
        }
        .listSectionSeparator(.hidden)
        .scrollContentBackground(.hidden)
        .background(NoteSelectionWatch(isAccented: $isAccented))      // the rows draw the selection, not the list
        .safeAreaPadding(.top, NoteRow.listTop)      // the first row starts below the header; the rest scroll up behind it
        .navigationTitle(RightSidebarTab.feed.title)
    }
}

/// Which topic is shown: the one chosen, or the first where none has been or the one chosen has gone.
enum FeedTopicChoice {
    static func topic(named name: String, in topics: [FeedTopic]) -> FeedTopic? { topics.first { $0.name == name } ?? topics.first }
}

/// The list's header, in the window's top strip: the Feed's name, where the note list has the folder's, and none of its menus (nothing is sorted or added here).
struct FeedListHeader: View {
    let sidebarVisible: Bool

    var body: some View {
        HStack {
            Text(RightSidebarTab.feed.title)
                .lineLimit(1)
                .themedFont(size: 14, weight: .semibold)
                .padding(.horizontal, ListHeader.titleInset).padding(.vertical, 7)
            Spacer(minLength: 0)
        }
        .padding(.leading, ListHeader.leadingInset(sidebarVisible: sidebarVisible)).padding(.trailing, ListHeader.trailingEdgeInset)
        .frame(height: WindowLayout.topStripHeight)
    }
}

/// The chosen topic's summary, where a note is open: its name as the note's title is, under the window's top strip, and the summary under it, in the text's own inset and one column that scrolls.
/// There is no toolbar over it, as the summary cannot be edited.
struct FeedReader: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.typography) private var typography
    @AppStorage(WindowLayout.feedTopic) private var storedTopic = ""

    var body: some View {
        let topic = FeedTopicChoice.topic(named: storedTopic, in: store.feedTopics)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let topic {
                    Text(topic.name)
                        .font(typography.font(.heading(1)))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, NoteTitleSpacing.bottom)
                }
                FeedPage(topic: topic, text: topic.flatMap { store.index.texts[$0.noteID] }, folder: store.state.feed.folder) { target, heading in
                    if topic != nil { store.followLink(target: target, heading: heading, fromFolder: store.state.feed.folder) }
                }
            }
            .padding(.horizontal, PreviewFragment.textLeading)      // in line with a note's text
            .padding(.top, NoteTitleSpacing.top)
            .padding(.bottom, HomeLayout.sideInsetMac)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(topic?.name)      // each topic starts at its top
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }
}
