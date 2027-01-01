import Testing
import Foundation
@testable import NoahOSCore

/// The Feed's topics and summaries, from invented notes.
@Suite struct FeedTests {
    private func note(_ title: String, in folder: String = "Resources") -> NoteRecord {
        NoteRecord(id: folder.isEmpty ? "\(title).md" : "\(folder)/\(title).md", title: title, folder: folder, modified: .distantPast, created: .distantPast, byteCount: 0, tags: [], contentSkipped: false)
    }

    @Test func eachFoldersOwnSummaryNoteIsATopicByName() {
        let notes = [note("Design Summary", in: "Resources/Design"), note("AI summary", in: "Resources/AI"), note("Product 10 Summary", in: "Resources/Product 10"), note("Product 2 Summary", in: "Resources/Product 2"),
                     note("Design Summary", in: "Resources"),                       // not in a folder of its own
                     note("Health Summary", in: "Resources/Design"),                // another folder's name
                     note("Weekly Summary", in: "Resources/AI"),                    // a note of the folder that happens to end in Summary
                     note("Health Summary", in: "Elsewhere/Health"),                // outside the Feed's folder
                     note("Deep Summary", in: "Resources/Design/Deep"),             // not directly in it
                     note("Notes", in: "Resources/AI")]
        let topics = Feed.topics(in: notes, folder: "Resources")
        #expect(topics.map(\.name) == ["AI", "Design", "Product 2", "Product 10"])
        #expect(topics[1].noteID == "Resources/Design/Design Summary.md")
    }

    @Test func aWorkspacesTopicsAndGoalsComeFromItsOwnSettings() {
        var index = WorkspaceIndex()
        index.notes = [note("Design Summary", in: "Resources/Design"), note("Design Summary", in: "Elsewhere/Design")]
        index.texts = ["Areas/NoahOS/Tasks/Goals Progress.md": "nope"]
        var state = WorkspaceState()
        #expect(Feed.topics(in: index, state: state).map(\.name) == ["Design"])
        state.feed.folder = "Elsewhere"
        #expect(Feed.topics(in: index, state: state).map(\.noteID) == ["Elsewhere/Design/Design Summary.md"])
        #expect(GoalsContent.make(index: index, state: state) == .unreadable("The note is not valid JSON."))
        state.goals.progressNote = "Somewhere else.md"
        #expect(GoalsContent.make(index: index, state: state) == .missing)
    }

    @Test func progressIsLoadingWhileItsNoteIsKnownAndNotRead() {
        let progress = NoteRecord(id: "Areas/NoahOS/Tasks/Goals Progress.md", title: "Goals Progress", folder: "Areas/NoahOS/Tasks", modified: .distantPast, created: .distantPast,
                                  byteCount: 10, tags: [], contentSkipped: false)
        let plan = note("2026 Development Plan", in: "Planner")
        var index = WorkspaceIndexer.listing(of: [progress, plan])
        let state = WorkspaceState()
        #expect(GoalsContent.make(index: index, state: state, isScanning: true) == .loading)      // as a workspace shown from its snapshot has it
        #expect(GoalsContent.make(index: index, state: state) == .missing)      // the scan is over, and the note was not read: it cannot be, and is not waited for
        #expect(GoalsContent.sources(index: index, state: state, year: 2026) == [progress.id, plan.id])
        index.texts[progress.id] = "nope"
        #expect(GoalsContent.make(index: index, state: state, isScanning: true) == .unreadable("The note is not valid JSON."))
        let undownloaded = NoteRecord(id: progress.id, title: progress.title, folder: progress.folder, modified: .distantPast, created: .distantPast, byteCount: 10, tags: [], contentSkipped: true)
        #expect(GoalsContent.make(index: WorkspaceIndexer.listing(of: [undownloaded]), state: state, isScanning: true) == .missing)      // not downloaded: not waited for
    }

    @Test func aSummaryIsShownWithoutItsFrontmatterAndTitle() {
        #expect(Feed.body(of: "---\nupdated: today\n---\n# Design\n\n#### Themes\n- One\n") == "#### Themes\n- One")
        #expect(Feed.body(of: "#### Themes\n- One\n") == "#### Themes\n- One")
        #expect(Feed.body(of: "---\na: b\n---\n\n") == "")
    }

    @Test func blocksAreHeadingsBulletsNumbersAndParagraphs() {
        let blocks = FeedMarkdown.blocks("#### Main\n- one\n  - nested\n\t- tabbed\n1. first\n2) second\nplain line\ncontinues\n\n##### Sub ##")
        #expect(blocks == [.heading(level: 4, text: "Main"), .bullet(indent: 0, text: "one"), .bullet(indent: 2, text: "nested"), .bullet(indent: 4, text: "tabbed"),
                           .numbered(1, indent: 0, text: "first"), .numbered(2, indent: 0, text: "second"),
                           .paragraph("plain line continues"), .heading(level: 5, text: "Sub")])
    }

    @Test func wikiLinksBecomeLinksTheViewCanFollow() throws {
        let text = FeedMarkdown.inline("See [[Note#Part|the part]], [[Plain]] and ![[pic.png]], not `[[code]]`.")
        let parts = text.components(separatedBy: "](")
        #expect(parts.count == 3)
        #expect(text.contains("[the part](") && text.contains("[Plain]("))
        #expect(text.contains("pic.png, not") && !text.contains("![["))
        let url = try #require(URL(string: String(parts[1].prefix { $0 != ")" })))
        #expect(WikiLinkURL.parse(url)?.target == "Note" && WikiLinkURL.parse(url)?.heading == "Part")
        #expect(FeedMarkdown.inline("a table cell [[Target \\| Alias]]").contains("[Alias]("))
    }

    @Test func theFeedsFolderFollowsAMoveAndLoadsLeniently() throws {
        var state = WorkspaceState()
        #expect(state.feed.folder == "Resources")
        state.movedFolder(from: "Resources", to: "Library/Resources")
        #expect(state.feed.folder == "Library/Resources")
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"feed": {"folder": 3}}"#.utf8)).feed == FeedSettings())
    }

    @Test func aBlockIsWhatTheRoomAroundItIsMadeFrom() {
        let blocks = FeedMarkdown.blocks("#### Title\n- one\n1. two\nSome text")
        #expect(blocks.map(\.flowKind) == [.heading(4), .item, .item, .text])
    }

    @Test func aSummaryIsCutIntoSectionsAtItsFourthLevelHeadings() {
        let blocks = FeedMarkdown.blocks("Intro\n\n#### Main Themes\n- one\n##### Sub\n- two\n#### Current Thinking\ntext\n### Outside\nmore\n#### Last\n- end")
        #expect(FeedMarkdown.segments(blocks, sectionLevel: 4) == [
            .loose([.paragraph("Intro")]),
            .section(title: "Main Themes", blocks: [.bullet(indent: 0, text: "one"), .heading(level: 5, text: "Sub"), .bullet(indent: 0, text: "two")]),
            .section(title: "Current Thinking", blocks: [.paragraph("text")]),
            .loose([.heading(level: 3, text: "Outside"), .paragraph("more")]),
            .section(title: "Last", blocks: [.bullet(indent: 0, text: "end")]),
        ])
        #expect(FeedMarkdown.segments([], sectionLevel: 4).isEmpty)
        #expect(FeedMarkdown.segments(FeedMarkdown.blocks("#### Empty"), sectionLevel: 4) == [.section(title: "Empty", blocks: [])])
    }

    @Test func aFencedBlockIsCodeAndAMermaidOneIsADiagram() {
        let blocks = FeedMarkdown.blocks("Intro\n```mermaid\ngraph TD\n  A --> B\n```\n~~~\n- not a bullet\n```\n~~~\n```swift\nlet x = 1")
        #expect(blocks == [.paragraph("Intro"), .code(language: "mermaid", text: "graph TD\n  A --> B"), .code(language: "", text: "- not a bullet\n```"), .code(language: "swift", text: "let x = 1")])
        #expect(blocks.map(\.isDiagram) == [false, true, false, false])
    }

    @Test func theTopicShownIsTheOneNamedOtherwiseTheFirst() {
        let topics = [FeedTopic(name: "Brand", noteID: "a"), FeedTopic(name: "Design", noteID: "b")]
        #expect(Feed.topic(named: "Design", in: topics)?.name == "Design")
        #expect(Feed.topic(named: "", in: topics)?.name == "Brand")
        #expect(Feed.topic(named: "Gone", in: topics)?.name == "Brand")
        #expect(Feed.topic(named: "Design", in: []) == nil)
    }
}
