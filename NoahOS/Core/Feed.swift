import Foundation

/// Where the Feed view finds its notes: the topic summaries an agent keeps up to date, each in the folder it summarizes, under one folder (`<Topic>/<Topic> Summary.md`).
nonisolated struct FeedSettings: Codable, Equatable, Sendable {
    var folder = "Resources"

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? folder
    }
}

/// One topic of the Feed: its name and the note that summarises it.
nonisolated struct FeedTopic: Equatable, Sendable, Identifiable {
    let name: String
    let noteID: String
    var id: String { name }
}

/// The Feed: a summary note for each topic of the person's resources, one topic at a time.
nonisolated enum Feed {
    private static let suffix = " Summary"

    /// What the Career section's row (Career Discovery's) is called, and what is stored as the chosen topic while it is the one shown (no topic can be named so: a folder's name has no control characters).
    static let careerTitle = "Job Opportunities"
    /// The titles of the topic list's two sections, shown while Career Discovery is on: its row under the first and the topics under the second.
    static let careerSection = "Career"
    static let topicsSection = "Topics"
    static let careerTag = "\u{1F}career"

    /// The topics, one for each folder directly in `folder` that holds its own summary, a note named `<Folder> Summary` (the folder is the topic: `Resources/AI/AI Summary.md` is the
    /// topic AI), by name.
    static func topics(in notes: [NoteRecord], folder: String) -> [FeedTopic] {
        notes.compactMap { note -> FeedTopic? in
            let topic = FolderPath.name(of: note.folder)
            guard !note.folder.isEmpty, FolderPath.parent(of: note.folder) == folder, note.title.caseInsensitiveCompare(topic + suffix) == .orderedSame else { return nil }
            return FeedTopic(name: topic, noteID: note.id)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The topics of a workspace, by the folder its settings name.
    static func topics(in index: WorkspaceIndex, state: WorkspaceState) -> [FeedTopic] { topics(in: index.notes, folder: state.feed.folder) }

    /// The topic to show: the one named, or the first where none is named or the one named has gone.
    static func topic(named name: String, in topics: [FeedTopic]) -> FeedTopic? { topics.first { $0.name == name } ?? topics.first }

    /// A summary as it is shown: without its frontmatter and the title heading it may open with (the list and the title say the topic).
    static func body(of text: String) -> String {
        var ns = text as NSString
        if let front = MarkdownBlocks.scan(text).frontmatter { ns = ns.replacingCharacters(in: front, with: "") as NSString }
        let trimmed = (ns as String).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first,
              first.hasPrefix("# ") else { return trimmed }
        return String(trimmed.dropFirst(first.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A summary's blocks. `text` is Markdown for one line of inline formatting: `[[links]]` are already links.
nonisolated enum FeedBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    /// `indent` is the leading whitespace in columns (a tab counts 4), as the editor measures a list item's.
    case bullet(indent: Int, text: String)
    case numbered(Int, indent: Int, text: String)
    case paragraph(String)
    /// A fenced code block (`` ``` `` or `~~~`): the language its opening fence names (lowercased, "" for none) and the lines between the fences, as written. One whose
    /// language is `mermaid` is a diagram (`isDiagram`), as in a note.
    case code(language: String, text: String)

    /// Whether the block is a Mermaid diagram.
    var isDiagram: Bool { if case .code(let language, _) = self { language == "mermaid" } else { false } }

    /// What the block is to the room around it (`Typography.gap`).
    var flowKind: FlowKind {
        switch self {
        case .heading(let level, _): .heading(level)
        case .bullet, .numbered: .item
        case .paragraph: .text
        case .code: .other
        }
    }
}

/// A summary cut at its section headings: what comes before the first (and what stands between sections, under a heading of a higher
/// level), and each section with the blocks under its heading.
nonisolated enum FeedSegment: Equatable, Sendable {
    case loose([FeedBlock])
    case section(title: String, blocks: [FeedBlock])
}

nonisolated enum FeedMarkdown {
    /// The level of a summary's own sections' headings: "Main Themes" and the rest are `####` (what is under one of them, a framework in "Frameworks and Models", is `#####`).
    static let sectionLevel = 4

    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})\s+(.*?)\s*#*\s*$"#)
    private static let bullet = try! NSRegularExpression(pattern: #"^([ \t]*)[-*+]\s+(.*)$"#)
    private static let numbered = try! NSRegularExpression(pattern: #"^([ \t]*)(\d+)[.)]\s+(.*)$"#)
    /// A code block's fence: three or more backticks or tildes, and the language after an opening one.
    private static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})\s*([^`\s]*)"#)

    static func blocks(_ markdown: String) -> [FeedBlock] {
        var blocks: [FeedBlock] = []
        var paragraph: [String] = []
        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(inline(paragraph.joined(separator: " ")))) }
            paragraph = []
        }
        /// The open code block: its fence (which a closing one must match, in its character and at least its length), language and lines so far. One that never closes runs to the end.
        var code: (fence: String, language: String, lines: [String])?
        for line in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if let open = code {
                if let m = match(fence, line), m[0].first == open.fence.first, m[0].count >= open.fence.count, m[1].isEmpty {
                    blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n"))); code = nil
                } else {
                    code?.lines.append(line)
                }
                continue
            }
            if let m = match(fence, line) { endParagraph(); code = (m[0], m[1].lowercased(), []); continue }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { endParagraph(); continue }
            if let m = match(heading, line) {
                endParagraph(); blocks.append(.heading(level: m[0].count, text: inline(m[1])))
            } else if let m = match(bullet, line) {
                endParagraph(); blocks.append(.bullet(indent: columns(m[0]), text: inline(m[1])))
            } else if let m = match(numbered, line) {
                endParagraph(); blocks.append(.numbered(Int(m[1]) ?? 1, indent: columns(m[0]), text: inline(m[2])))
            } else {
                paragraph.append(line.trimmingCharacters(in: .whitespaces))
            }
        }
        endParagraph()
        if let open = code { blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n"))) }
        return blocks
    }

    /// `[[Target#Heading|Alias]]` as a link the view can follow (`WikiLinkURL`), shown as its alias, else its target; embeds as their name.
    static func inline(_ text: String) -> String {
        var result = text as NSString
        for link in WikiLinkFinder.find(in: text).reversed() {
            let label = (link.alias ?? link.target).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            let replacement = link.isEmbed ? label : WikiLinkURL.make(target: link.target, heading: link.heading).map { "[\(label)](\($0.absoluteString))" } ?? label
            result = result.replacingCharacters(in: link.range, with: replacement) as NSString
        }
        return result as String
    }

    private static func columns(_ indent: String) -> Int { indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } }

    private static func match(_ pattern: NSRegularExpression, _ line: String) -> [String]? {
        let ns = line as NSString
        guard let m = pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
    }
}

extension FeedMarkdown {
    /// The blocks cut into sections at each heading of `level` (the summaries' own `####`). A section runs to the next heading of its level or a
    /// higher one (a `###`, which is not in a section); the headings of a lower level (`#####`) are part of it.
    static func segments(_ blocks: [FeedBlock], sectionLevel level: Int) -> [FeedSegment] {
        var segments: [FeedSegment] = []
        var loose: [FeedBlock] = []
        var title: String?
        var body: [FeedBlock] = []
        func end() {
            if let name = title { segments.append(.section(title: name, blocks: body)) }
            else if !loose.isEmpty { segments.append(.loose(loose)) }
            title = nil; body = []; loose = []
        }
        for block in blocks {
            if case .heading(let headingLevel, let text) = block, headingLevel <= level {
                end()
                if headingLevel == level { title = text } else { loose = [block] }
            } else if title != nil {
                body.append(block)
            } else {
                loose.append(block)
            }
        }
        end()
        return segments
    }
}
