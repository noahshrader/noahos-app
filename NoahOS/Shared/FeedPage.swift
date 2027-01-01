import SwiftUI

/// What the Feed shows on every screen it is shown on: one topic's summary note, or what stands in for it until there is one. The
/// topics are a list, beside the summary on the Mac and an iPad and before it on an iPhone, so choosing among them is the host's.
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
                SidebarNotice(title: "No summaries yet", text: "Each topic is a folder in “\(folder)” with a note of its own called “<Topic> Summary”. They are listed here once there are some.")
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
        let segments = FeedMarkdown.segments(blocks, sectionLevel: FeedMarkdown.sectionLevel)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                switch segment {
                case .loose(let blocks):
                    flow(blocks).padding(.top, index == 0 ? 0 : typography.gap(from: .other, to: blocks[0].flowKind))
                case .section(let title, let blocks):
                    style.section(title, AnyView(EmptyView()), AnyView(flow(blocks)), .outlined)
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
            Text(attributed(text)).noteText(.heading(level))
        case .bullet(let indent, let text):
            SidebarListItem(indent: indent) { Text(attributed(text)).noteText() }
        case .numbered(let number, let indent, let text):
            SidebarListItem(marker: .number(number), indent: indent) { Text(attributed(text)).noteText() }
        case .paragraph(let text):
            Text(attributed(text)).noteText()
        case .code(_, let text):
            if block.isDiagram { FeedDiagram(source: text) } else { FeedCodeBlock(text: text) }
        }
    }

    /// A line of Markdown as styled text, with code in the code font on the editor's grey, as a note has it.
    private func attributed(_ markdown: String) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = typography.font(.code)
            text[run.range].backgroundColor = Color(Palette.Fill.muted)
        }
        return text
    }
}

/// A code block in a summary: its lines in a code block's type, as written, on the box a note's code block has (`Palette.Fill.subtle`, `Typography.codeBlockPadding`, `codeBlockRadius`), scrolling sideways where a line is longer than the column.
struct FeedCodeBlock: View {
    let text: String
    @Environment(\.typography) private var typography

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text).font(typography.font(.codeBlock)).fixedSize().textSelection(.enabled).padding(typography.codeBlockPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(Palette.Fill.subtle), in: RoundedRectangle(cornerRadius: typography.codeBlockRadius, style: .continuous))
    }
}

/// A Mermaid diagram in a summary, drawn as a note draws it (`MermaidRenderer`, `MermaidLook`): centred in the column, no wider than it, in the light or the dark drawing as the page is. Until it
/// has been drawn, and if Mermaid cannot read it, it is its code (`FeedCodeBlock`).
struct FeedDiagram: View {
    let source: String
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme
    @State private var waiter = Waiter()
    @State private var width: CGFloat = 0

    /// Asks the renderer for the diagram, and is told once it has been drawn: the view is drawn again then.
    @Observable @MainActor final class Waiter {
        var settled = 0
        func state(of source: String) -> MermaidRenderer.State {
            _ = settled
            return MermaidRenderer.shared.state(of: source, for: self) { [weak self] in self?.settled += 1 }
        }
    }

    var body: some View {
        Group {
            if case .ready(let diagram) = waiter.state(of: source), width > 0 {
                let look = MermaidLook(diagram, width: width, typography: typography)
                let dark = colorScheme == .dark
                Canvas { context, _ in context.withCGContext { look.draw(at: .zero, in: $0, dark: dark) } }
                    .frame(height: look.size.height)
                    .accessibilityLabel("Diagram")
            } else {
                FeedCodeBlock(text: source)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
