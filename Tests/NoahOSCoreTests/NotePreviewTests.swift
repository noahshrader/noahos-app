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

    @Test func theChecklistIsTheTasksUnderItsHeadingWithTheirBoxesAndNoEmphasis() {
        let text = "## Habits\n- [ ] **Diet**\n- [x] **Exercise** (30 minutes)\n  - [X] `Reading`\nnot a task\n- plain bullet\n## Reflection\n- [ ] elsewhere\n"
        #expect(NotePreview.checklist(under: "habits", in: text) == [.init(title: "Diet", isDone: false), .init(title: "Exercise (30 minutes)", isDone: true), .init(title: "Reading", isDone: true)])
    }

    @Test func aSectionEndsAtTheNextHeadingOfItsLevelOrAboveButNotAtADeeperOne() {
        let text = "# Day\n### Habits\n- [ ] a\n#### Notes\n- [x] b\n### Other\n- [ ] c\n"
        #expect(NotePreview.checklist(under: "Habits", in: text).map(\.title) == ["a", "b"])
    }

    @Test func noSectionOrNoTasksMeansNoChecklist() {
        #expect(NotePreview.checklist(under: "Habits", in: "## Reflection\n- [ ] x\n").isEmpty)
        #expect(NotePreview.checklist(under: "Habits", in: "## Habits\nnothing here\n").isEmpty)
        #expect(NotePreview.checklist(under: "Habits", in: "").isEmpty)
    }
}
