import Testing
@testable import NoahOSCore

@Suite struct NotePreviewTests {
    @Test func theLinesAreThoseOfTheTextWithNoMarkdownMarkers() {
        let text = "---\ntags: [a]\n---\n# Dec 26\n\n## Plan\n- [ ] call\n- [x] write\n> quoted\n1. first\n\nplain words\n"
        #expect(NotePreview.lines(of: text, title: "Dec 26") == ["Plan", "call", "write", "quoted", "first", "plain words"])
    }

    @Test func aFirstHeadingThatIsNotTheTitleIsKept() {
        #expect(NotePreview.lines(of: "# Other\nbody", title: "Dec 26") == ["Other", "body"])
    }

    @Test func codeFencesAreSkippedAndTheLinesAreCapped() {
        let text = "```\ncode\n```\n" + (1...20).map { "line \($0)" }.joined(separator: "\n")
        let lines = NotePreview.lines(of: text, title: "", maxLines: 3)
        #expect(lines == ["code", "line 1", "line 2"])
    }

    @Test func aNoteWithNothingInItHasNoLines() {
        #expect(NotePreview.lines(of: "---\na: b\n---\n\n", title: "x").isEmpty && NotePreview.lines(of: "", title: "x").isEmpty)
    }
}
