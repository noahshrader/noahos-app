import SwiftUI

/// What the Feed shows on every screen it is shown on: one topic's summary note, or what stands in for it until there is one. The
/// topics are tabs on the Mac and a menu on the phone, so choosing among them is the host's.
struct FeedPage: View {
    /// The topic shown, if the folder has any summaries.
    let topic: FeedTopic?
    let text: String?
    /// The folder the summaries are in, for what the page says without any.
    let folder: String
    let follow: (_ target: String, _ heading: String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let topic {
                FeedSummary(topic: topic, text: text, follow: follow)
            } else {
                SidebarNotice(title: "No summaries yet", text: "Each topic is a note called “<Topic> Summary” in the “\(folder)” folder. They show here as tabs once there are some.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One topic's summary note, as headings, bullets and paragraphs.
struct FeedSummary: View {
    let topic: FeedTopic
    let text: String?
    /// What a `[[link]]` in the summary does when it is followed.
    let follow: (_ target: String, _ heading: String?) -> Void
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
                follow(link.target, link.heading)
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
            text[run.range].backgroundColor = Color(Palette.quaternaryLabel)
        }
        return text
    }
}
