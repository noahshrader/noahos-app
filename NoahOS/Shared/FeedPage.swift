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
    @Environment(\.pageSectionStyle) private var sectionStyle

    /// The level of a summary's own section headings ("Main Themes" and the rest).
    private static let sectionLevel = 4

    var body: some View {
        let blocks = FeedMarkdown.blocks(Feed.body(of: text ?? ""))
        if blocks.isEmpty {
            SidebarNotice(title: "Nothing to show", text: "“\(topic.noteID)” has no summary in it yet.")
        } else {
            Group {
                if let sectionStyle {
                    sections(of: blocks, style: sectionStyle)
                } else {
                    flow(blocks)
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                guard let link = WikiLinkURL.parse(url) else { return .systemAction }
                follow(link.target, link.heading)
                return .handled
            })
        }
    }

    /// The blocks in a flow, each the room from the one before it (`Typography.gap`) below it.
    private func flow(_ blocks: [FeedBlock]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(of: block).padding(.top, index == 0 ? 0 : gap(from: blocks[index - 1], to: block))
            }
        }
    }

    /// The summary as its host sets its sections (`PageSectionStyle`): each under its heading, and what is between them in a flow. A
    /// section brings its own room above it, which is its heading's.
    private func sections(of blocks: [FeedBlock], style: PageSectionStyle) -> some View {
        let segments = FeedMarkdown.segments(blocks, sectionLevel: Self.sectionLevel)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                switch segment {
                case .loose(let blocks):
                    flow(blocks).padding(.top, index == 0 ? 0 : typography.gap(from: .other, to: blocks[0].flowKind))
                case .section(let title, let blocks):
                    style.section(title, AnyView(EmptyView()), AnyView(flow(blocks)))
                }
            }
        }
    }

    /// The room between two blocks (`Typography.gap`).
    private func gap(from previous: FeedBlock, to block: FeedBlock) -> CGFloat {
        typography.gap(from: previous.flowKind, to: block.flowKind)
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
