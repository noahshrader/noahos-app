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
            VStack(alignment: .leading, spacing: 12) {
                if let topic {
                    FeedSummary(topic: topic, text: store.index.texts[topic.noteID])
                } else {
                    SidebarNotice(title: "No summaries yet", text: "Each topic is a note called “<Topic> Summary” in the “\(store.state.feed.folder)” folder. They show here as tabs once there are some.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, 24)
        }
        .id(topic?.name)   // each topic starts at its top
        .sidebarTabs(topics.map { .init(id: $0.name, title: $0.name) }, selection: Binding(get: { topic?.name }, set: { storedTopic = $0 ?? "" }))
    }
}

/// One topic's summary note, as headings, bullets and paragraphs.
private struct FeedSummary: View {
    let topic: FeedTopic
    let text: String?
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography

    var body: some View {
        let blocks = FeedMarkdown.blocks(Feed.body(of: text ?? ""))
        if blocks.isEmpty {
            SidebarNotice(title: "Nothing to show", text: "“\(topic.noteID)” has no summary in it yet.")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                    view(of: block).padding(.top, index == 0 ? 0 : gap(from: blocks[index - 1], to: block))
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                guard let link = WikiLinkURL.parse(url) else { return .systemAction }
                store.follow(target: link.target, heading: link.heading, fromFolder: store.state.feed.folder, noteID: topic.noteID)
                return .handled
            })
        }
    }

    /// The room between two blocks, as a note has it: none between the items of a list, a heading's own room above it, and the room of
    /// a blank line between the rest.
    private func gap(from previous: FeedBlock, to block: FeedBlock) -> CGFloat {
        switch (previous, block) {
        case (.bullet, .bullet), (.bullet, .numbered), (.numbered, .bullet), (.numbered, .numbered): 0
        case (_, .heading(let level, _)): typography.spaceBefore(heading: level)
        case (.heading, _): 0
        default: typography.lineHeight(.body) / 2
        }
    }

    @ViewBuilder private func view(of block: FeedBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(attributed(text)).font(typography.font(.heading(level))).fixedSize(horizontal: false, vertical: true)
        case .bullet(let indent, let text):
            SidebarListItem(indent: indent) { Text(attributed(text)).noteText() }
        case .numbered(let number, let indent, let text):
            SidebarListItem(marker: .number(number), indent: indent) { Text(attributed(text)).noteText() }
        case .paragraph(let text):
            Text(attributed(text)).noteText()
        }
    }

    /// A line of Markdown as styled text, with code in the code font on the editor's grey, as a note has it.
    private func attributed(_ markdown: String) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = typography.font(.code)
            text[run.range].backgroundColor = Color(nsColor: .quaternaryLabelColor)
        }
        return text
    }
}
