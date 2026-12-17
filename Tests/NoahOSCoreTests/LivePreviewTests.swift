import Testing
import Foundation
@testable import NoahOSCore

private func slice(_ text: String, _ r: NSRange) -> String { (text as NSString).substring(with: r) }

@Suite struct PreviewLineTests {
    func kinds(_ text: String) -> [PreviewLine.Kind] { LivePreviewModel.parse(text).lines.map(\.kind) }

    @Test func blockKinds() {
        let text = "# One\n###### Six\n####### seven\n> q\n> > deep\n- a\n* b\n+ c\n- [ ] t\n- [x] d\n1. one\n2) two\nplain\n"
        #expect(kinds(text) == [.heading(1), .heading(6), .paragraph, .quote(depth: 1), .quote(depth: 2), .bullet, .bullet, .bullet,
                                .task(checked: false), .task(checked: true), .ordered, .ordered, .paragraph, .paragraph])
    }

    @Test func markersAndTextStart() {
        let text = "## Title\n\t- item\n- [ ] todo\n"
        let lines = LivePreviewModel.parse(text).lines
        #expect(slice(text, NSRange(location: lines[0].range.location, length: lines[0].textStart - lines[0].range.location)) == "## ")
        #expect(lines[1].indent == 4 && slice(text, NSRange(location: lines[1].textStart, length: NSMaxRange(lines[1].range) - lines[1].textStart)) == "item")
        #expect(slice(text, NSRange(location: lines[2].textStart, length: NSMaxRange(lines[2].range) - lines[2].textStart)) == "todo")
        #expect(slice(text, lines[1].hiddenPrefix!) == "\t- ")
    }

    @Test func notBlocksWithoutTheirSpace() {
        #expect(kinds("#tag\n-dash\n1.5 x\n**bold**\n-\n") == [.paragraph, .paragraph, .paragraph, .paragraph, .paragraph, .paragraph])
    }

    @Test func rulesNeedThreeAndAreNotBullets() {
        #expect(kinds("---\n***\n___\n- - -\n--\n") == [.rule, .rule, .rule, .rule, .paragraph, .paragraph])
    }

    @Test func fencesFrontmatterAndCode() {
        let text = "---\ntitle: x\n---\n# H\n```swift\n# not a heading\n- not a bullet\n```\nafter\n"
        #expect(kinds(text) == [.frontmatter, .frontmatter, .frontmatter, .heading(1), .fence, .code, .code, .fence, .paragraph, .paragraph])
    }

    @Test func aLongerFenceIsNotClosedByAShorterOne() {
        #expect(kinds("````\ncode\n```\nstill code\n````\nafter") == [.fence, .code, .code, .code, .fence, .paragraph])
    }

    @Test func anUnclosedFenceRunsToTheEnd() {
        #expect(kinds("text\n```\ncode\nmore") == [.paragraph, .fence, .code, .code])
        #expect(kinds("```\ncode\n") == [.fence, .code, .code])
    }

    @Test func linesCoverTheTextAndEmptyTextHasOneLine() {
        let text = "a\n\nb"
        let lines = LivePreviewModel.parse(text).lines
        #expect(lines.map(\.range) == [NSRange(location: 0, length: 1), NSRange(location: 2, length: 0), NSRange(location: 3, length: 1)])
        #expect(LivePreviewModel.parse("").lines.count == 1)
        #expect(LivePreviewModel.parse("a\n").lines.count == 2)
    }

    @Test func onlyNewlineBreaksALine() {
        // U+2028 and U+0085 are ordinary characters in a Markdown line
        #expect(LivePreviewModel.parse("a\u{2028}b\u{85}c").lines.count == 1)
    }
}

@Suite struct PreviewInlineTests {
    func inlines(_ text: String) -> [(PreviewInline.Kind, String)] {
        LivePreviewModel.parse(text).lines.flatMap(\.inlines).map { ($0.kind, slice(text, $0.content)) }
    }

    @Test func emphasis() {
        let got = inlines("**b** *i* _u_ __bb__ ***bi*** ~~s~~ ==h== `c`")
        #expect(got.map(\.1) == ["b", "i", "u", "bb", "bi", "s", "h", "c"])
        #expect(got.map(\.0) == [.bold, .italic, .italic, .bold, .boldItalic, .strike, .highlight, .code])
    }

    @Test func markersAreTheRestOfTheElement() {
        let text = "x **bold** y"
        let i = LivePreviewModel.parse(text).lines[0].inlines[0]
        #expect(slice(text, i.leadingMarker) == "**" && slice(text, i.trailingMarker) == "**" && slice(text, i.range) == "**bold**")
    }

    @Test func notEmphasis() {
        #expect(inlines("2 * 3 * 4").isEmpty)
        #expect(inlines("snake_case_name and a_b_c").isEmpty)
        #expect(inlines(#"\*not italic\*"#).isEmpty)
        #expect(inlines("** spaced **").isEmpty)
        #expect(inlines("a **unclosed").isEmpty)
    }

    @Test func nestingAndCode() {
        let got = inlines("**bold *and italic* text** and `**not bold**`")
        #expect(got.map(\.0) == [.bold, .italic, .code])
        #expect(got.map(\.1) == ["bold *and italic* text", "and italic", "**not bold**"])
    }

    @Test func emphasisDoesNotCrossLines() {
        #expect(inlines("**a\nb**").isEmpty)
    }

    @Test func nothingInCodeBlocksOrFrontmatterExceptLinks() {
        #expect(inlines("```\n**x** `y`\n```\n").isEmpty)
        #expect(inlines("---\na: **x**\n---\n").isEmpty)
        #expect(inlines("---\nrel: \"[[Note]]\"\n---\n").map(\.1) == ["Note"])
    }

    @Test func markerCharactersOfTheLineAreNotEmphasis() {
        // `* item *x*`: the first star is the bullet
        #expect(inlines("* item *x*").map(\.1) == ["x"])
        #expect(inlines("- **bold** item").map(\.1) == ["bold"])
        #expect(inlines("# **Head**").map(\.1) == ["Head"])
    }

    @Test func wikiLinksShowTheAliasOrTheTarget() {
        let text = "[[Note]] [[Folder/Note#Head|shown]] ![[img.png]]"
        let got = inlines(text)
        #expect(got.map(\.1) == ["Note", "shown", "![[img.png]]"])
        #expect(got[0].0 == .wikiLink(target: "Note", heading: nil))
        #expect(got[1].0 == .wikiLink(target: "Folder/Note", heading: "Head"))
        #expect(got[2].0 == .embed)
    }

    @Test func markdownLinksButNotImages() {
        let got = inlines("[text](https://a.b/c_d_e) ![alt](pic.png)")
        #expect(got.map(\.1) == ["text"])
        #expect(got[0].0 == .link(href: "https://a.b/c_d_e"))
    }

    @Test func underscoresInsideAUrlAreNotItalic() {
        #expect(inlines("[t](http://x/_a_/b)").map(\.0) == [.link(href: "http://x/_a_/b")])
    }

    @Test func positionsAreUTF16() {
        let text = "😀 **b** é *i*"
        let got = LivePreviewModel.parse(text).lines[0].inlines
        #expect(got.map { slice(text, $0.range) } == ["**b**", "*i*"])
    }
}

@Suite struct PreviewCaretTests {
    @Test func onlyLinksShowTheirMarkers() {
        let text = "a **bold** [l](u) ![[img.png]]"
        let inlines = LivePreviewModel.parse(text).lines[0].inlines
        #expect(inlines.map(\.markers) == [.hidden, .revealedByCaret, .shown])
        let link = inlines[1]
        #expect(!link.isTouched(by: NSRange(location: 0, length: 0)))
        #expect(link.isTouched(by: NSRange(location: link.range.location, length: 0)))        // against the opening marker
        #expect(link.isTouched(by: NSRange(location: link.content.location, length: 0)))
        #expect(link.isTouched(by: NSRange(location: NSMaxRange(link.range), length: 0)))     // against the closing marker
        #expect(!link.isTouched(by: NSRange(location: NSMaxRange(link.range) + 1, length: 0)))
    }

    @Test func lineIndexAtLineEndsAndStarts() {
        let model = LivePreviewModel.parse("ab\ncd\n")
        #expect(model.lineIndex(at: 0) == 0 && model.lineIndex(at: 2) == 0 && model.lineIndex(at: 3) == 1 && model.lineIndex(at: 6) == 2)
        #expect(model.lineIndexes(touching: NSRange(location: 1, length: 4)) == 0...1)
    }

    @Test func formatAtCaret() {
        let text = "## **Title** here\n- *item*\n"
        let model = LivePreviewModel.parse(text)
        #expect(model.format(at: NSRange(location: 6, length: 0)) == CaretFormat(heading: 2, bold: true))
        #expect(model.format(at: NSRange(location: 16, length: 0)) == CaretFormat(heading: 2))
        let item = (text as NSString).range(of: "item").location
        #expect(model.format(at: NSRange(location: item, length: 0)) == CaretFormat(bullet: true, italic: true))
        #expect(LivePreviewModel.parse("```\nx\n```").format(at: NSRange(location: 5, length: 0)).codeBlock)
    }

    @Test func theCaretNeverRestsInAHiddenMarker() {
        let text = "para\n- item\n\t1. two\n"
        let model = LivePreviewModel.parse(text)
        let bullet = model.lines[1], ordered = model.lines[2]
        // arriving anywhere in "- " lands at the start of the text
        for p in bullet.range.location..<bullet.textStart { #expect(model.restingCaret(p, from: 0) == bullet.textStart) }
        // stepping left from the text start goes to the end of the previous line
        #expect(model.restingCaret(bullet.textStart - 1, from: bullet.textStart) == bullet.range.location - 1)
        // the visible number of an ordered item can be reached; only its indentation is skipped
        #expect(model.restingCaret(ordered.range.location, from: 0) == ordered.markerStart)
        #expect(model.restingCaret(ordered.markerStart, from: 0) == ordered.markerStart)
        #expect(model.restingCaret(bullet.textStart, from: 0) == bullet.textStart)
        #expect(model.restingCaret(2, from: 0) == 2)
    }

    @Test func headingsQuotesAndRulesHideTheirMarkersToo() {
        let text = "## Title\n> quote\n---\nend"
        let model = LivePreviewModel.parse(text)
        #expect(model.lines.map { $0.hiddenPrefix.map { slice(text, $0) } } == ["## ", "> ", "---", nil])
        #expect(model.restingCaret(1, from: 8) == 3)          // into the "## " from elsewhere: to the start of the title
        #expect(model.restingCaret(2, from: 3) == 3)          // on the first line there is nowhere before it to step to
        #expect(model.restingCaret(10, from: 11) == 8)        // the quote's "> ": left from its text goes to the end of the title
        #expect(model.restingCaret(19, from: 20) == 16)       // inside a rule: left goes to the line before
        #expect(model.restingCaret(20, from: 18) == 20)       // the end of a rule is a place to be
    }

    @Test func theCaretRestsOutsideHiddenEmphasisMarkers() {
        // **bold**: markers at 0..<2 and 6..<8
        let model = LivePreviewModel.parse("**bold**")
        #expect(model.restingCaret(1, from: 7) == 0 && model.restingCaret(2, from: 5) == 0)   // a click or jump: outside, before
        #expect(model.restingCaret(6, from: 3) == 8 && model.restingCaret(7, from: 0) == 8)   // outside, after
        // arrow keys never stop where nothing changes on screen
        #expect(model.restingCaret(1, from: 0) == 3)          // right across the opening marker: after "b"
        #expect(model.restingCaret(2, from: 3) == 0)          // left back across it: before "b"
        #expect(model.restingCaret(6, from: 5) == 8)          // right across the closing marker
        #expect(model.restingCaret(7, from: 8) == 5)          // left across it: before "d"
        #expect(model.restingCaret(4, from: 3) == 4)          // inside the word nothing changes
        // a one-character span, one-character markers
        let single = LivePreviewModel.parse("*b*")
        #expect(single.restingCaret(1, from: 0) == 3 && single.restingCaret(2, from: 3) == 0)
        // links keep their markers (and the caret) because they show when the caret is there
        #expect(LivePreviewModel.parse("[a](u)").restingCaret(1, from: 0) == 1)
    }
}

@Suite struct PreviewPerformanceTests {
    @Test func aLargeNoteParsesQuickly() {
        var text = ""
        for i in 0..<6000 {
            text += i % 7 == 0 ? "## Heading \(i)\n" : i % 5 == 0 ? "- item **bold** and *it* with [[Link \(i)]]\n" : "Some prose with `code` and ==mark== number \(i), plus more words here.\n"
        }
        #expect(text.utf16.count > 300_000)
        let start = Date()
        let model = LivePreviewModel.parse(text)
        let seconds = Date().timeIntervalSince(start)
        print("PREVIEW parse \(text.utf16.count) chars, \(model.lines.count) lines in \(String(format: "%.0f", seconds * 1000)) ms")
        #expect(model.lines.count == 6001)
        #expect(seconds < 1.5)
    }
}

@Suite struct PreviewFormattingTests {
    func apply(_ edit: TextEdit?, to text: String) -> String? { edit?.applied(to: text) }
    func sel(_ l: Int, _ n: Int = 0) -> NSRange { NSRange(location: l, length: n) }

    @Test func quoteAndBody() {
        #expect(apply(Formatting.toggle(.quote, in: "text", selection: sel(0)), to: "text") == "> text")
        #expect(apply(Formatting.toggle(.quote, in: "> text", selection: sel(3)), to: "> text") == "text")
        #expect(apply(Formatting.toggle(.quote, in: "- item", selection: sel(0)), to: "- item") == "> item")
        #expect(apply(Formatting.toggle(.body, in: "## Head", selection: sel(0)), to: "## Head") == "Head")
        #expect(apply(Formatting.toggle(.body, in: "- [ ] task", selection: sel(0)), to: "- [ ] task") == "task")
        #expect(Formatting.toggle(.body, in: "plain", selection: sel(0)) == nil)
    }

    @Test func returnAtTheStartOfAHeadingMovesItDown() {
        let text = "## Title"
        let edit = Formatting.returnKey(in: text, caret: 3)      // the caret rests after the hidden marker
        #expect(apply(edit, to: text) == "\n## Title" && edit?.selection == sel(4))
        #expect(Formatting.returnKey(in: text, caret: 5) == nil)  // inside the text: an ordinary newline
        #expect(Formatting.returnKey(in: "## ", caret: 3) == nil)  // an empty heading too
    }

    @Test func returnContinuesAQuote() {
        #expect(Formatting.returnKey(in: "> hi", caret: 4)?.replacement == "\n> ")
        #expect(apply(Formatting.returnKey(in: "> ", caret: 2), to: "> ") == "")        // an empty quote line ends it
    }

    @Test func codeBlockWrapsAndUnwraps() {
        let wrapped = "```\na\nb\n```"
        #expect(apply(Formatting.toggleCodeBlock(in: "a\nb", selection: sel(0, 3)), to: "a\nb") == wrapped)
        #expect(apply(Formatting.toggleCodeBlock(in: "x\n\ny", selection: sel(2)), to: "x\n\ny") == "x\n```\n\n```\ny")
        #expect(apply(Formatting.toggleCodeBlock(in: wrapped, selection: sel(5)), to: wrapped) == "a\nb")
        #expect(apply(Formatting.toggleCodeBlock(in: "p\n" + wrapped + "\nq", selection: sel(7)), to: "p\n" + wrapped + "\nq") == "p\na\nb\nq")
        #expect(apply(Formatting.toggleCodeBlock(in: "```\n```", selection: sel(0)), to: "```\n```") == "")
        #expect(apply(Formatting.toggleCodeBlock(in: "```swift\ncode", selection: sel(11)), to: "```swift\ncode") == "code")
    }

    @Test func links() {
        let a = Formatting.link(in: "see text now", selection: sel(4, 4))
        #expect(a.applied(to: "see text now") == "see [text]() now" && a.selection == sel(4 + 4 + 3))
        let b = Formatting.link(in: "ab", selection: sel(1))
        #expect(b.applied(to: "ab") == "a[]()b" && b.selection == sel(2))
        let c = Formatting.link(in: "https://x.y", selection: sel(0, 11))
        #expect(c.applied(to: "https://x.y") == "[](https://x.y)" && c.selection == sel(1))
    }

    @Test func listItemsIndentWithTab() {
        let text = "- a\n- b\nplain"
        #expect(apply(Formatting.indent(.deeper, in: text, selection: sel(0, 7)), to: text) == "\t- a\n\t- b\nplain")
        #expect(apply(Formatting.indent(.shallower, in: "\t- a", selection: sel(2)), to: "\t- a") == "- a")
        #expect(apply(Formatting.indent(.shallower, in: "      - a", selection: sel(8)), to: "      - a") == "  - a")   // up to four spaces
        #expect(Formatting.indent(.shallower, in: "- a", selection: sel(0)) == nil)
        #expect(Formatting.indent(.deeper, in: "plain", selection: sel(0)) == nil)            // Tab keeps its ordinary meaning
        #expect(Formatting.indent(.deeper, in: "## head", selection: sel(0)) == nil)
    }

    @Test func backspaceAtTheStartOfAListItemRemovesItsHiddenMarker() {
        let text = "a\n\t- item"
        let model = LivePreviewModel.parse(text)
        let start = model.lines[1].textStart
        let edit = model.backspace(at: start, in: text)
        #expect(edit?.applied(to: text) == "a\nitem" && edit?.selection == sel(2))
        #expect(model.backspace(at: start + 1, in: text) == nil)                       // ordinary backspace elsewhere
        let ordered = LivePreviewModel.parse("1. x")
        #expect(ordered.backspace(at: 3, in: "1. x") == nil)      // a visible number is deleted like any text
    }

    @Test func backspaceAtTheStartOfAHeadingQuoteOrRuleTakesTheStyleOff() {
        func back(_ text: String, _ caret: Int) -> String? { LivePreviewModel.parse(text).backspace(at: caret, in: text)?.applied(to: text) }
        #expect(back("## Title", 3) == "Title")
        #expect(back("a\n> quoted", 4) == "a\nquoted")
        #expect(back("---", 3) == "")
        #expect(back("## ", 3) == "")                    // a heading with nothing typed yet
        #expect(back("## Title", 5) == nil)              // inside the title: ordinary
    }

    @Test func deletingNextToAStyledSpanNeverBreaksItsMarkers() {
        func back(_ text: String, _ caret: Int) -> TextEdit? { LivePreviewModel.parse(text).backspace(at: caret, in: text) }
        func fwd(_ text: String, _ caret: Int) -> TextEdit? { LivePreviewModel.parse(text).deleteForward(at: caret, in: text) }
        // after the span, Backspace deletes its last character, and the caret stays after the span
        #expect(back("a **bold** b", 10)?.applied(to: "a **bold** b") == "a **bol** b" && back("a **bold** b", 10)?.selection == sel(9))
        // before the span, Delete deletes its first character
        #expect(fwd("a **bold** b", 2)?.applied(to: "a **bold** b") == "a **old** b" && fwd("a **bold** b", 2)?.selection == sel(2))
        // the last character takes the whole element with it, not leaving `****`
        #expect(back("a **b** c", 7)?.applied(to: "a **b** c") == "a  c")
        #expect(fwd("a **b** c", 2)?.applied(to: "a **b** c") == "a  c")
        #expect(back("**🎉**", 6)?.applied(to: "**🎉**") == "")
        // everywhere else the keys keep their ordinary meaning
        #expect(back("a **bold** b", 5) == nil && fwd("a **bold** b", 5) == nil && back("a **bold** b", 12) == nil && fwd("a **bold** b", 12) == nil)
        #expect(back("a **bold** b", 0) == nil && fwd("", 0) == nil)
    }

    @Test func markdownLinkTargets() {
        #expect(MarkdownLink.vaultTarget("Notes/Plan%20A.md#Goals")?.target == "Notes/Plan A.md")
        #expect(MarkdownLink.vaultTarget("Notes/Plan%20A.md#Goals")?.heading == "Goals")
        #expect(MarkdownLink.vaultTarget("<My Note.md>")?.target == "My Note.md")
        #expect(MarkdownLink.vaultTarget("pic.png \"title\"")?.target == "pic.png")
        #expect(MarkdownLink.vaultTarget("#Heading")?.target == "" && MarkdownLink.vaultTarget("#Heading")?.heading == "Heading")
        #expect(MarkdownLink.vaultTarget("https://example.com") == nil)
        #expect(MarkdownLink.vaultTarget("mailto:a@b.c") == nil)
        #expect(MarkdownLink.vaultTarget("") == nil)
    }
}

@Suite struct PreviewDiffTests {
    func compare(_ old: String, _ new: String) -> (head: Int, tail: Int) {
        LivePreviewModel.parse(old).unchangedLines(comparedWith: LivePreviewModel.parse(new))
    }

    @Test func aChangeInOneLineLeavesTheRest() {
        let old = (0..<10).map { "line \($0) with **bold**" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "line 4 with", with: "line 4 was here with")
        let r = compare(old, new)
        #expect(r.head == 4 && r.tail == 5)
    }

    @Test func insertedLinesShiftTheTail() {
        let r = compare("a\nb\nc\nd", "a\nb\nNEW\nNEW2\nc\nd")
        #expect(r.head == 2 && r.tail == 2)
    }

    @Test func removedLinesToo() {
        let r = compare("a\n## b\n- c\nd\ne", "a\n## b\ne")
        #expect(r.head == 2 && r.tail == 1)
    }

    @Test func linesAreComparedByStructureNotByCharacters() {
        // the caller adds the lines that were typed in: same structure, different characters, counts as unchanged here
        let r = compare("one\ntwo\nthree", "one\nTWO\nthree")
        #expect(r.head == 3 && r.tail == 0)
    }

    @Test func openingAFenceRestylesEverythingBelowIt() {
        // the lines after an opened fence are code now, so they are not the same lines any more
        let old = "a\nb\n- c\nd"
        let new = "a\n```\nb\n- c\nd"
        let r = compare(old, new)
        #expect(r.head == 1 && r.tail == 0)
    }

    @Test func identicalTextChangesNothing() {
        let r = compare("a\n- b\n## c", "a\n- b\n## c")
        #expect(r.head == 3 && r.tail == 0)
    }

    @Test func aMarkerEditedOnALineIsAChange() {
        let r = compare("one\n- two\nthree", "one\n## two\nthree")
        #expect(r.head == 1 && r.tail == 1)
    }

    @Test func linesBeforeAnEditAreNeverMistakenForTheTailOfAShorterText() {
        let r = compare("x\nx\nx", "x\nx")
        #expect(r.head + r.tail <= 2)
    }
}
