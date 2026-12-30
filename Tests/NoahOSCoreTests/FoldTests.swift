import Testing
import Foundation
@testable import NoahOSCore

@Suite struct HeadingFoldTests {
    private let note = """
    # Title
    intro

    ## One
    a
    ### Deep
    b
    ## Two
    c
    ## Empty

    ## Two
    d
    """

    private func model(_ text: String? = nil) -> LivePreviewModel { LivePreviewModel.parse(text ?? note) }

    @Test func aSectionRunsToTheNextHeadingOfTheSameOrAHigherLevel() {
        let m = model()
        let byText = Dictionary(uniqueKeysWithValues: m.headings.map { ($0.key, $0) })
        #expect(byText["1|Title|0"]?.section == 1..<13)          // everything: nothing ends a level-1 section
        #expect(byText["2|One|0"]?.section == 4..<7)             // takes its ### with it
        #expect(byText["3|Deep|0"]?.section == 6..<7)
        #expect(byText["2|Two|0"]?.section == 8..<9)
    }

    @Test func aHeadingWithOnlyBlankLinesUnderItCannotFold() {
        #expect(model().headings.first { $0.key == "2|Empty|0" }?.hasContent == false)
        #expect(model("# A\n## B\ntext").headings.first { $0.key == "1|A|0" }?.hasContent == true)   // a heading is content
    }

    @Test func headingsWithTheSameTextAreToldApartByTheirOrder() {
        let keys = model().headings.map(\.key)
        #expect(keys.contains("2|Two|0") && keys.contains("2|Two|1"))
    }

    @Test func foldingHidesTheSectionButNotItsHeading() {
        let m = model()
        #expect(m.hiddenLines(folded: ["2|One|0"]) == [4, 5, 6])
        #expect(m.hiddenLines(folded: ["2|One|0", "3|Deep|0"]) == [4, 5, 6])      // nested folds hide inside the outer one
        #expect(m.hiddenLines(folded: ["2|Empty|0"]).isEmpty)
        #expect(m.hiddenLines(folded: ["2|Gone|0"]).isEmpty)
        #expect(m.fold(hiding: 6, folded: ["2|One|0", "3|Deep|0"])?.key == "2|One|0")
    }

    @Test func aHeadingInsideACodeBlockIsNotOne() {
        #expect(model("# A\n```\n# not\n```\ntext").headings.map(\.key) == ["1|A|0"])
    }

    @Test func onlyKeysOfFoldableHeadingsAreKept() {
        #expect(model().foldKeys(in: ["2|One|0", "2|Empty|0", "2|Gone|0"]) == ["2|One|0"])
    }
}

@Suite struct FoldStateTests {
    @Test func foldsAreSavedPerNoteAndTravelWithIt() throws {
        var s = WorkspaceState()
        s.setFoldedHeadings(["2|One|0", "2|Two|0"], in: "A.md")
        let back = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(s))
        #expect(back.foldedHeadings(in: "A.md") == ["2|One|0", "2|Two|0"])
        var renamed = back
        renamed.renamed("A.md", to: "B.md")
        #expect(renamed.foldedHeadings(in: "B.md").count == 2 && renamed.foldedHeadings(in: "A.md").isEmpty)
        renamed.removed("B.md")
        #expect(renamed.folds.isEmpty)
    }

    @Test func aNoteWithNothingFoldedHasNoEntry() {
        var s = WorkspaceState()
        s.setFoldedHeadings(["2|One|0"], in: "A.md")
        s.setFoldedHeadings([], in: "A.md")
        #expect(s.folds.isEmpty)
    }

    @Test func aStateFileFromBeforeFoldsStillLoads() throws {
        let s = try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"version":1,"pins":["x.md"]}"#.utf8))
        #expect(s.pins == ["x.md"] && s.folds.isEmpty)
    }

    @Test func foldsFollowAMovedFolder() {
        var s = WorkspaceState()
        s.setFoldedHeadings(["2|One|0"], in: "Old/A.md")
        s.movedFolder(from: "Old", to: "New")
        #expect(s.foldedHeadings(in: "New/A.md") == ["2|One|0"])
    }
}

@Suite struct HeadingFoldEdgeTests {
    @Test func sectionsAreRightWhenLevelsSkipAndReturn() {
        let m = LivePreviewModel.parse("## A\na\n#### B\nb\n### C\nc\n# D\nd")
        func section(_ key: String) -> Range<Int>? { m.headings.first { $0.key == key }?.section }
        #expect(section("2|A|0") == 1..<6)      // a deeper heading (#### then ###) does not end it, a level-1 one does
        #expect(section("4|B|0") == 3..<4)      // ended by the shallower ### that follows
        #expect(section("3|C|0") == 5..<6)
        #expect(section("1|D|0") == 7..<8)
        #expect(m.heading(atLine: 4)?.key == "3|C|0" && m.heading(atLine: 1) == nil)
    }
}

@Suite struct ExpandedFolderTests {
    @Test func openFoldersAreRememberedAndTravelWithTheWorkspace() throws {
        var s = WorkspaceState()
        s.setExpanded("Projects", true); s.setExpanded("Areas/Career", true); s.setExpanded("Projects", true)
        #expect(s.expandedFolders == ["Areas/Career", "Projects"] && s.isExpanded("Projects"))
        s.setExpanded("Projects", false)
        #expect(!s.isExpanded("Projects") && s.isExpanded("Areas/Career"))
        let back = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        // an older file without the key still loads, with nothing open
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"version":1,"pins":["a.md"]}"#.utf8)).expandedFolders.isEmpty)
    }

    @Test func openFoldersFollowAMovedFolder() {
        var s = WorkspaceState()
        s.setExpanded("Projects", true); s.setExpanded("Projects/Alpha", true); s.setExpanded("Areas", true)
        s.movedFolder(from: "Projects", to: "Areas/Projects")
        #expect(s.expandedFolders == ["Areas", "Areas/Projects", "Areas/Projects/Alpha"])
    }
}
