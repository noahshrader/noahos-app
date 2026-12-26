import Testing
import Foundation
@testable import NoahOSCore

@Suite struct CodeBlockEditingTests {
    private func apply(_ edit: TextEdit?, to text: String) -> String? { edit.map { ($0.applied(to: text)) } }

    @Test func fencesOfAClosedBlockWithCodeAreHidden() {
        let m = LivePreviewModel.parse("a\n```\ncode\n```\nb")
        #expect(m.isHiddenFence(1) && m.isHiddenFence(3) && !m.isHiddenFence(0) && !m.isHiddenFence(2))
        #expect(m.codeBlock(containing: 2) == CodeBlock(opener: 1, closer: 3, last: 3))
        #expect(m.codeBlock(containing: 4) == nil)
    }

    @Test func fencesStayShownWhenThereIsNoCodeOrNoEnd() {
        #expect(!LivePreviewModel.parse("```\n```").isHiddenFence(0))
        #expect(!LivePreviewModel.parse("```\ncode").isHiddenFence(0))
        #expect(!LivePreviewModel.parse("```asdf").isHiddenFence(0))
    }

    @Test func theCopiedCodeIsTheLinesBetweenTheFences() {
        let text = "a\n```swift\nlet x = 1\n\nprint(x)\n```\nb"
        let m = LivePreviewModel.parse(text)
        let block = m.codeBlock(containing: 2)!
        #expect(m.code(of: block).map { (text as NSString).substring(with: $0) } == "let x = 1\n\nprint(x)")
        let open = LivePreviewModel.parse("```\none\ntwo")      // never closed: to the end of the note
        #expect(open.code(of: open.codeBlocks[0]).map { ("```\none\ntwo" as NSString).substring(with: $0) } == "one\ntwo")
        let empty = LivePreviewModel.parse("```\n```")
        #expect(empty.code(of: empty.codeBlocks[0]) == nil)
    }

    @Test func theCopyButtonIsOnTheFirstLineThatShowsAnything() {
        let hidden = LivePreviewModel.parse("```\ncode\n```").codeBlocks[0]
        #expect(hidden.copyLine == 1)                                  // the fences are padding: the code's first line
        #expect(LivePreviewModel.parse("```\n```").codeBlocks[0].copyLine == 0)      // the fences shown: the opening one
        #expect(hidden.holdsCopy(atLine: 1) && !hidden.holdsCopy(atLine: 0) && !hidden.holdsCopy(atLine: 2))   // only the copy line, and only with code to copy
        #expect(!LivePreviewModel.parse("```\n```").codeBlocks[0].holdsCopy(atLine: 0))
    }

    @Test func aCaretNeverRestsOnAHiddenFence() {
        let text = "a\n```\ncode\n```\nb"            // lines start at 0, 2, 6, 11, 15
        let m = LivePreviewModel.parse(text)
        #expect(m.restingCaret(2, from: 1) == 6)       // down onto the opening fence: into the code
        #expect(m.restingCaret(5, from: 6) == 1)       // up onto it: to the end of the line above
        #expect(m.restingCaret(11, from: 10) == 15)    // down onto the closing fence: out to the line below
        #expect(m.restingCaret(11, from: 15) == 10)    // up onto it: into the code, at its end
        let atEnd = LivePreviewModel.parse("```\ncode\n```")
        #expect(atEnd.restingCaret(9, from: 8) == 8)   // nothing below: stays in the code
    }

    @Test func aTapOnAHiddenFenceFromOutsideTheBlockIsInIt() {
        let text = "a\n```\ncode\n```\nb"            // lines start at 0, 2, 6, 11, 15
        let m = LivePreviewModel.parse(text)
        #expect(m.restingCaret(2, from: 16) == 6)      // the room above the code, with the caret below the block: into the code, not above it
        #expect(m.restingCaret(11, from: 0) == 10)     // the room below it, with the caret above the block: at the end of the code, not below it
    }

    @Test func returnInsideACodeBlockIsAnOrdinaryNewline() {
        #expect(Formatting.returnKey(in: "```\ncode\n\n```", caret: 9) == nil)       // an empty last line: a blank line in the code is allowed
        #expect(Formatting.returnKey(in: "```\n\n```", caret: 4) == nil)
        #expect(Formatting.returnKey(in: "```\ncode\n```", caret: 8) == nil)
    }

    @Test func theThirdBacktickOnALineOfItsOwnMakesTheBlock() {
        // the caret ends on the empty line inside, and the block is closed, so that no fence is shown
        #expect(apply(Formatting.fenceTyped("`", at: NSRange(location: 2, length: 0), in: "``"), to: "``") == "```\n\n```")
        let after = "Intro\n``"
        let edit = Formatting.fenceTyped("`", at: NSRange(location: 8, length: 0), in: after)
        #expect(apply(edit, to: after) == "Intro\n```\n\n```" && edit?.selection == NSRange(location: 10, length: 0))
        #expect(LivePreviewModel.parse("Intro\n```\n\n```").isHiddenFence(1))
    }

    @Test func aBacktickThatIsNotTheThirdOnItsLineIsTypedAsItIs() {
        #expect(Formatting.fenceTyped("`", at: NSRange(location: 1, length: 0), in: "`") == nil)                  // the second
        #expect(Formatting.fenceTyped("`", at: NSRange(location: 6, length: 0), in: "word``") == nil)             // after other text
        #expect(Formatting.fenceTyped("`", at: NSRange(location: 1, length: 0), in: "``x") == nil)                // not at the end of the line
        #expect(Formatting.fenceTyped("`", at: NSRange(location: 2, length: 1), in: "``x") == nil)                // replacing a selection
        #expect(Formatting.fenceTyped("x", at: NSRange(location: 2, length: 0), in: "``") == nil)                 // another character
        #expect(Formatting.fenceTyped("`", at: NSRange(location: 8, length: 0), in: "```\na\n``\n```") == nil)     // inside a code block
    }

    @Test func downFromTheLastLineOfACodeBlockMakesALineBelow() {
        let text = "```\ncode\n```"
        let edit = LivePreviewModel.parse(text).lineBelowCodeBlock(from: 8)
        #expect(apply(edit, to: text) == "```\ncode\n```\n" && edit?.selection == NSRange(location: 13, length: 0))
        #expect(LivePreviewModel.parse(text).lineBelowCodeBlock(from: 6) != nil)                // anywhere on the last line
        #expect(LivePreviewModel.parse("```\ncode\nmore\n```").lineBelowCodeBlock(from: 6) == nil)   // not the last line
        #expect(LivePreviewModel.parse(text).lineBelowCodeBlock(from: 6, onLastVisualLine: false) == nil)
        #expect(LivePreviewModel.parse(text).lineBelowCodeBlock(from: 6, atEndOfLine: true) == nil)
        let before = "```\ncode\n```\nafter"
        #expect(apply(LivePreviewModel.parse(before).lineBelowCodeBlock(from: 8), to: before) == "```\ncode\n```\n\nafter")
        #expect(LivePreviewModel.parse("```\ncode\n```\n\nafter").lineBelowCodeBlock(from: 8) == nil)   // an empty line is there already
    }

    @Test func returnAfterTypingTheOpeningFenceClosesTheBlock() {
        let edit = Formatting.returnKey(in: "text\n```", caret: 8)
        #expect(apply(edit, to: "text\n```") == "text\n```\n\n```" && edit?.selection == NSRange(location: 9, length: 0))
        #expect(apply(Formatting.returnKey(in: "```swift", caret: 8), to: "```swift") == "```swift\n\n```")
        #expect(Formatting.returnKey(in: "```\nalready code", caret: 3) == nil)     // a block with something in it is left alone
    }

    @Test func returnGivesTheSameResultFromAModelAlreadyParsed() {
        let texts = ["- one\n- two", "- [ ] task", "1. a", "```\n- not a list\n```", "see https://example.com", "## Head", "plain"]
        for text in texts {
            let caret = (text as NSString).length
            #expect(Formatting.returnKey(in: text, caret: caret, model: LivePreviewModel.parse(text)) == Formatting.returnKey(in: text, caret: caret), "\(text)")
        }
    }

    @Test func returnInCodeDoesNotContinueAList() {
        #expect(Formatting.returnKey(in: "```\n- not a list\n```", caret: 16) == nil)
    }

    @Test func backspaceAtTheStartOfACodeBlockTurnsItBackIntoText() {
        let text = "```\ncode\nmore\n```"
        let edit = LivePreviewModel.parse(text).backspace(at: 4, in: text)
        #expect(apply(edit, to: text) == "code\nmore")
    }

    @Test func backspaceOnTheEmptyLineUnderACodeBlockTakesTheLineAwayAndGoesBackIntoTheCode() {
        // (text, the caret on the empty line, what is left, the end of the code)
        let cases: [(String, Int, String, Int)] = [("```\ncode\n```\n", 13, "```\ncode\n```", 8), ("a\n```\ncode\n```\n\nb", 15, "a\n```\ncode\n```\nb", 10)]
        for (text, caret, left, codeEnd) in cases {
            let edit = LivePreviewModel.parse(text).backspace(at: caret, in: text)
            #expect(apply(edit, to: text) == left)
            #expect(edit?.selection == NSRange(location: codeEnd, length: 0))
        }
    }

    @Test func theLineBreaksBesideAHiddenFenceAreNotDeleted() {
        let text = "a\n```\ncode\n```\nb"
        let m = LivePreviewModel.parse(text)
        #expect(apply(m.backspace(at: 15, in: text), to: text) == text)                  // start of "b": the fence is not deleted
        #expect(m.backspace(at: 15, in: text)?.selection == NSRange(location: 10, length: 0))
        #expect(apply(m.deleteForward(at: 1, in: text), to: text) == text)               // end of "a": the fence is not joined to it
    }
}

@Suite struct MermaidBlockTests {
    @Test func aClosedMermaidBlockIsFoundWithItsSource() {
        let text = "before\n```mermaid\ngraph TD\n  A --> B\n```\nafter\n"
        let found = LivePreviewModel.parse(text).mermaid
        #expect(found == [MermaidBlock(lines: 1...4, source: "graph TD\n  A --> B")])
    }

    @Test func tildesAndCaseAndSpacesAroundTheLanguageStillCount() {
        #expect(LivePreviewModel.parse("~~~Mermaid\nA-->B\n~~~").mermaid.count == 1)
        #expect(LivePreviewModel.parse("``` mermaid \nA-->B\n```").mermaid.count == 1)
    }

    @Test func otherLanguagesAndNoLanguageAreNotDiagrams() {
        #expect(LivePreviewModel.parse("```swift\nlet a = 1\n```").mermaid.isEmpty)
        #expect(LivePreviewModel.parse("```\nA-->B\n```").mermaid.isEmpty)
        #expect(LivePreviewModel.parse("```mermaid-like\nA-->B\n```").mermaid.isEmpty)
    }

    @Test func aBlockThatNeverClosesOrHasNothingInItIsNotADiagram() {
        #expect(LivePreviewModel.parse("```mermaid\nA-->B\n").mermaid.isEmpty)
        #expect(LivePreviewModel.parse("```mermaid\n```").mermaid.isEmpty)
    }

    @Test func severalDiagramsAreEachFoundAndALineKnowsItsDiagram() {
        let model = LivePreviewModel.parse("```mermaid\nA\n```\ntext\n```mermaid\nB\n```\n")
        #expect(model.mermaid.map(\.source) == ["A", "B"])
        #expect(model.mermaid(containingLine: 1)?.source == "A" && model.mermaid(containingLine: 3) == nil && model.mermaid(containingLine: 5)?.source == "B")
    }

    @Test func aCodeBlockInsideAFrontmatterOrACellIsNotOne() {
        #expect(LivePreviewModel.parse(cell: "```mermaid\nA-->B\n```").mermaid.isEmpty)
    }
}
