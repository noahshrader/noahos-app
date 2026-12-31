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
        #expect(got[2].0 == .embed(EmbedRef(raw: "img.png", kind: .wiki), width: nil))
    }

    @Test func imagesAreEmbedsAndWebImagesAreNot() {
        let got = inlines("![alt|300](my%20pic.png) ![](https://a.b/c.png) ![[a.png|120x80]] ![[b.png|big]]")
        #expect(got.map(\.0) == [.embed(EmbedRef(raw: "my pic.png", kind: .markdown), width: 300),
                                 .embed(EmbedRef(raw: "a.png", kind: .wiki), width: 120),
                                 .embed(EmbedRef(raw: "b.png", kind: .wiki), width: nil)])
    }

    @Test func onlyAfterABarIsAltTextAWidth() {
        func width(_ text: String) -> Int? {
            guard case .embed(_, let width) = LivePreviewModel.parse(text).lines[0].inlines[0].kind else { return nil }
            return width
        }
        #expect(width("![300](a.png)") == nil)         // the alt text is the number 300, not a request for it
        #expect(width("![a|300](a.png)") == 300)
        #expect(width("![|300](a.png)") == 300)
        #expect(width("![a|b|120x80](a.png)") == 120)
        #expect(width("![a|big](a.png)") == nil)
    }

    @Test func aLineOfNothingButAnEmbedIsASoleEmbed() {
        func sole(_ text: String) -> String? { LivePreviewModel.parse(text).lines.first?.soleEmbed?.ref.raw }
        #expect(sole("![[a.png]]") == "a.png")
        #expect(sole("![](a.png)") == "a.png")
        #expect(sole("![[a.png]] and words") == nil)
        #expect(sole("words ![[a.png]]") == nil)
        #expect(sole("- ![[a.png]]") == nil)
        #expect(sole("![[a.png]] ![[b.png]]") == nil)
    }

    @Test func markdownLinksAreLinksAndImagesAreEmbeds() {
        let got = inlines("[text](https://a.b/c_d_e) ![alt](pic.png)")
        #expect(got.map(\.1) == ["text", "![alt](pic.png)"])
        #expect(got[0].0 == .link(href: "https://a.b/c_d_e"))
        #expect(got[1].0 == .embed(EmbedRef(raw: "pic.png", kind: .markdown), width: nil))
    }

    @Test func anAddressMayHaveParenthesesInIt() {
        let text = "[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language)) and [b](http://x/y) after (not a link)"
        let got = inlines(text)
        #expect(got.map(\.0) == [.link(href: "https://en.wikipedia.org/wiki/Swift_(programming_language)"), .link(href: "http://x/y")])
        #expect(got.map(\.1) == ["Swift", "b"])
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
    @Test func onlyEmbedsAndTagsShowTheirMarkers() {
        let text = "a **bold** [l](u) [[note]] ![[img.png]]"
        let inlines = LivePreviewModel.parse(text).lines[0].inlines
        #expect(inlines.map(\.markers) == [.hidden, .hidden, .hidden, .shown])      // a link's too: it is edited in a sheet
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
        // links hide theirs as emphasis does: `[a](u)` has `[` before and `](u)` after "a", so the caret goes across the one letter
        let link = LivePreviewModel.parse("[a](u)")
        #expect(link.restingCaret(1, from: 0) == 6 && link.restingCaret(5, from: 6) == 0)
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

    @Test func aLinkReplacesTheSelectionOrIsInsertedAtTheCaret() {
        let a = Formatting.link(text: "text", address: "https://x.y", replacing: sel(4, 4))
        #expect(a.applied(to: "see text now") == "see [text](https://x.y) now" && a.selection == sel(4 + 4 + 3 + 11 + 1))
        #expect(Formatting.link(text: "", address: "https://x.y", replacing: sel(1)).applied(to: "ab") == "a[https://x.y](https://x.y)b")
        #expect(Formatting.link(text: "a [b]\nc", address: "https://x.y", replacing: sel(0)).replacement == "[a (b) c](https://x.y)")
    }

    @Test func aStyleAskedForAtAnEmptyCaretWaitsForWhatIsTyped() {
        // an empty pair is not a span and would show as Markdown, so the editor keeps the style until something is typed
        #expect(Formatting.startsStyle(.bold, in: "a b", selection: sel(1)))
        #expect(Formatting.startsStyle(.code, in: "a b", selection: NSRange(location: 1, length: 0)))
        #expect(!Formatting.startsStyle(.bold, in: "a b", selection: sel(1, 1)))        // a selection is wrapped at once
        #expect(!Formatting.startsStyle(.bold, in: "a **b** c", selection: sel(4)))     // inside a bold span the style comes off
    }

    @Test func whatIsTypedUnderPendingStylesIsWrittenInThem() throws {
        var text = "a "
        var pending = PendingStyle(styles: [.bold], location: 2)
        func type(_ typed: String) throws {
            let r = try #require(Formatting.typing(typed, under: pending, in: text))
            text = r.edit.applied(to: text); pending = r.pending
        }
        try type("hi")
        #expect(text == "a **hi**")
        try type("!")
        #expect(text == "a **hi!**")
        try type(" ")                       // a space cannot end a span, so it waits after it
        #expect(text == "a **hi!** ")
        try type("you")                     // and the span takes it in when more comes
        #expect(text == "a **hi! you**")
        try type(" and ")
        #expect(text == "a **hi! you and** ")
        #expect(pending.location == (text as NSString).length)   // the caret is after the markers
        #expect(LivePreviewModel.parse(text).lines[0].inlines.map(\.kind) == [.bold])
    }

    @Test func manyStylesAreWrittenOutermostFirstAndWhitespaceBeforeTheFirstThingIsPlain() throws {
        let both = PendingStyle(styles: [.bold, .italic, .strike, .code])
        #expect(Formatting.typing("x", under: both, in: "")?.edit.replacement == "~~***`x`***~~")
        let first = try #require(Formatting.typing("  x", under: PendingStyle(styles: [.italic]), in: ""))
        #expect(first.edit.replacement == "  *x*")
        // only whitespace: nothing to style yet, and the style stays pending
        let space = try #require(Formatting.typing(" ", under: PendingStyle(styles: [.code]), in: ""))
        #expect(space.edit.replacement == " " && space.pending == PendingStyle(styles: [.code], location: 1))
        // a line break ends it, and so does text that is not as the style left it
        #expect(Formatting.typing("a\nb", under: both, in: "") == nil)
        #expect(Formatting.typing("a", under: PendingStyle(styles: [.bold], location: 3, closing: 2), in: "abc") == nil)
    }

    @Test func aLinksAddressIsWhatWasTypedWithAScheme() {
        #expect(Formatting.linkAddress("  https://x.y/a  ") == "https://x.y/a")
        #expect(Formatting.linkAddress("x.y/a") == "https://x.y/a")
        #expect(Formatting.linkAddress("mailto:a@b.c") == "mailto:a@b.c")
        #expect(Formatting.linkAddress("https://en.wikipedia.org/wiki/A_(b)") == "https://en.wikipedia.org/wiki/A_%28b%29")
        #expect(Formatting.linkAddress("   ") == nil && Formatting.linkAddress("not an address") == nil)
    }

    @Test func theLinkPromptStartsWithTheSelectionAndItsAddressIfItIsOne() {
        func fields(_ text: String) -> (String, String) {
            let sheet = Formatting.LinkSheet(text: text, selection: NSRange(location: 0, length: (text as NSString).length))
            return (sheet.name, sheet.address)
        }
        #expect(fields("a word") == ("a word", ""))
        #expect(fields("https://x.y/a") == ("https://x.y/a", "https://x.y/a"))
        #expect(fields("") == ("", ""))
    }

    @Test func backspaceAtTheStartOfTheTextTakesAnEmptyFirstLineAwayBeforeGoingUpToTheTitle() {
        #expect(Formatting.removingEmptyLineBelowTitle(in: "\nb", textStart: 0) == TextEdit(range: NSRange(location: 0, length: 1), replacement: "", selection: NSRange(location: 0, length: 0)))
        let withProperties = "---\na: b\n---\n\nb"
        let start = LivePreviewModel.parse(withProperties).textStart
        #expect(Formatting.removingEmptyLineBelowTitle(in: withProperties, textStart: start)?.range == NSRange(location: start, length: 1) && start > 0)
        #expect(Formatting.removingEmptyLineBelowTitle(in: "text\n", textStart: 0) == nil)
        #expect(Formatting.removingEmptyLineBelowTitle(in: "", textStart: 0) == nil)
    }

    @Test func anAddressAtTheEndOfALineBecomesALinkOnReturn() {
        func after(_ t: String, caret: Int? = nil) -> String? { Formatting.returnKey(in: t, caret: caret ?? (t as NSString).length)?.applied(to: t) }
        #expect(after("https://x.y/a") == "[https://x.y/a](https://x.y/a)\n")
        #expect(after("see https://x.y/a") == "see [https://x.y/a](https://x.y/a)\n")
        #expect(after("see https://x.y/a.") == "see [https://x.y/a](https://x.y/a).\n")
        #expect(after("(see https://x.y/a)") == "(see [https://x.y/a](https://x.y/a))\n")   // the parenthesis it did not open is not its own
        #expect(after("see https://x.y/a_(b)") == "see [https://x.y/a_(b)](https://x.y/a_(b))\n")
        #expect(after("- https://x.y") == "- [https://x.y](https://x.y)\n- ")      // a list goes on after it
        #expect(after("- [ ] https://x.y") == "- [ ] [https://x.y](https://x.y)\n- [ ] ")
        #expect(after("## https://x.y") == "## [https://x.y](https://x.y)\n")
    }

    @Test func anAddressThatIsAlreadyPartOfSomethingIsLeftAlone() {
        func after(_ t: String, caret: Int? = nil) -> String? { Formatting.returnKey(in: t, caret: caret ?? (t as NSString).length)?.applied(to: t) }
        #expect(after("[a](https://x.y)") == nil)
        #expect(after("<https://x.y>") == nil)
        #expect(after("`https://x.y`") == nil)
        #expect(after("https://x.y z") == nil)
        #expect(after("```\nhttps://x.y", caret: 16) == nil)             // in a code block
        #expect(after("http://") == nil)
        #expect(after("https://x.y and more", caret: 9) == nil)           // not at the end of the line: an ordinary newline
        #expect(after("---\ntitle: https://x.y\n---\n", caret: 21) == nil)   // in the properties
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

    @Test func aSelectionThatBeginsInAHiddenMarkerIsReplacedAfterIt() {
        func visible(_ text: String, _ range: NSRange) -> String {
            let r = LivePreviewModel.parse(text).visibleRange(of: range)
            return (text as NSString).replacingCharacters(in: r, with: "X")
        }
        // the first character of a nested bullet, selected from where its line starts: the indentation and the marker stay
        #expect(visible("- a\n\t- item", NSRange(location: 4, length: 4)) == "- a\n\t- Xtem")
        #expect(visible("- a\n- [ ] item", NSRange(location: 4, length: 7)) == "- a\n- [ ] Xtem")
        #expect(visible("## Title", NSRange(location: 0, length: 4)) == "## Xitle")
        #expect(visible("> quoted", NSRange(location: 0, length: 3)) == "> Xuoted")
        #expect(visible("1. a\n\t1. item", NSRange(location: 5, length: 4)) == "1. a\n\tXitem")   // an ordered item's number shows, so only its indentation stays
        // a selection that is only the marker, begins in the text, or goes on to other lines is as it was
        #expect(visible("- item", NSRange(location: 0, length: 2)) == "X" + "item")
        #expect(visible("- item", NSRange(location: 2, length: 2)) == "- Xem")
        #expect(visible("- a\n- b", NSRange(location: 0, length: 7)) == "X")
        #expect(visible("plain", NSRange(location: 0, length: 3)) == "Xin")
        // deleting such a selection leaves the marker too, and an ordinary one is left to the view
        let item = "- a\n\t- item"
        let model = LivePreviewModel.parse(item)
        #expect(model.deletion(ofSelection: NSRange(location: 4, length: 4))?.applied(to: item) == "- a\n\t- tem")
        #expect(model.deletion(ofSelection: NSRange(location: 8, length: 2)) == nil)
    }

    @Test func backspaceAtTheStartOfAHeadingQuoteOrRuleTakesTheStyleOff() {
        func back(_ text: String, _ caret: Int) -> String? { LivePreviewModel.parse(text).backspace(at: caret, in: text)?.applied(to: text) }
        #expect(back("## Title", 3) == "Title")
        #expect(back("a\n> quoted", 4) == "a\nquoted")
        #expect(back("---", 3) == "")
        #expect(back("## ", 3) == "")                    // a heading with nothing typed yet
        #expect(back("## Title", 5) == nil)              // inside the title: ordinary
    }

    @Test func aLineEndsOrStartsAHeadingOrATableForTheRoomAroundIt() {
        let model = LivePreviewModel.parse("a\n### H\n| x | y |\n| --- | --- |\n| 1 | 2 |\nb")
        #expect(model.spacedBlock(startingAt: 1) == .heading(3) && model.spacedBlock(endingAt: 1) == .heading(3))
        #expect(model.spacedBlock(startingAt: 2) == .table && model.spacedBlock(endingAt: 2) == nil)      // the table's first row starts it
        #expect(model.spacedBlock(endingAt: 4) == .table && model.spacedBlock(startingAt: 4) == nil)      // and its last row ends it
        #expect(model.spacedBlock(startingAt: 0) == nil && model.spacedBlock(endingAt: 5) == nil)      // text is neither
    }

    @Test func backspaceAtTheStartOfAHeadingUnderAnEmptyLineTakesThatLineAwayAndKeepsTheLevel() {
        let text = "a\n\n## Title\n\nb"
        let edit = LivePreviewModel.parse(text).backspace(at: 6, in: text)
        #expect(edit?.applied(to: text) == "a\n## Title\n\nb" && edit?.selection == sel(5))
        // under a line with text the heading goes up onto it: its words join the line's end, the marker going with the line break, and the caret is at the join
        let under = "a\n## Title"
        let joined = LivePreviewModel.parse(under).backspace(at: 5, in: under)
        #expect(joined?.applied(to: under) == "aTitle" && joined?.selection == sel(1))
        // under a code block (its fences hidden) the caret goes to the end of the code, and nothing is joined into the fence
        let code = "```\nx\n```\n## T"
        let model = LivePreviewModel.parse(code)
        #expect(model.isHiddenFence(2) && model.backspace(at: 13, in: code) == TextEdit(range: sel(13), replacement: "", selection: sel(5)))
        // other styles keep taking the style off, empty line or not
        let quote = "a\n\n> q"
        #expect(LivePreviewModel.parse(quote).backspace(at: 5, in: quote)?.applied(to: quote) == "a\n\nq")
    }

    @Test func backspaceAtTheFirstLinesHeadingGoesToTheTitleAndKeepsTheHeading() {
        let model = LivePreviewModel.parse("## a\nb")
        #expect(model.isAtTextStart(3) && model.firstCaret == 3)     // the start of its words is where a heading lower down joins the line above
        #expect(!model.isAtTextStart(4))
        // a list item's or a quote's marker is taken off first, as it is lower down; then the line is at the text's start
        let list = LivePreviewModel.parse("- a\nb")
        #expect(!list.isAtTextStart(2) && list.firstCaret == 2 && list.backspace(at: 2, in: "- a\nb")?.applied(to: "- a\nb") == "a\nb")
        #expect(LivePreviewModel.parse("a\nb").isAtTextStart(0))
    }

    @Test func backspaceInAnEmptyHeadingTakesItAwayWholeAndGoesUpALine() {
        func back(_ text: String, _ caret: Int) -> TextEdit? { LivePreviewModel.parse(text).backspace(at: caret, in: text) }
        let edit = back("Intro\n### ", 10)
        #expect(edit?.applied(to: "Intro\n### ") == "Intro" && edit?.selection == sel(5))
        let middle = back("a\n## \nb", 5)
        #expect(middle?.applied(to: "a\n## \nb") == "a\nb" && middle?.selection == sel(1))
        // the first line: Backspace goes up to the title, and an empty heading is taken away on the way
        #expect(LivePreviewModel.parse("## \nb").isAtTextStart(3))
        #expect(Formatting.removingEmptyLineBelowTitle(in: "## \nb", textStart: 0)?.applied(to: "## \nb") == "b")
        #expect(Formatting.removingEmptyLineBelowTitle(in: "### ", textStart: 0)?.applied(to: "### ") == "")
        #expect(Formatting.removingEmptyLineBelowTitle(in: "## a\nb", textStart: 0) == nil)
        #expect(Formatting.removingEmptyLineBelowTitle(in: "#\nb", textStart: 0) == nil)      // not a heading until it has its space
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
        #expect(MarkdownLink.workspaceTarget("Notes/Plan%20A.md#Goals")?.target == "Notes/Plan A.md")
        #expect(MarkdownLink.workspaceTarget("Notes/Plan%20A.md#Goals")?.heading == "Goals")
        #expect(MarkdownLink.workspaceTarget("<My Note.md>")?.target == "My Note.md")
        #expect(MarkdownLink.workspaceTarget("pic.png \"title\"")?.target == "pic.png")
        #expect(MarkdownLink.workspaceTarget("#Heading")?.target == "" && MarkdownLink.workspaceTarget("#Heading")?.heading == "Heading")
        #expect(MarkdownLink.workspaceTarget("https://example.com") == nil)
        #expect(MarkdownLink.workspaceTarget("mailto:a@b.c") == nil)
        #expect(MarkdownLink.workspaceTarget("") == nil)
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

/// An embedded file is an object: selected and deleted whole, with no text typed into it.
@Suite struct EmbedObjectTests {
    // lines: 0 "Intro", 1 "![[a.png]]", 2 "", 3 "Below", 4 "![[b.png]]"
    let text = "Intro\n![[a.png]]\n\nBelow\n![[b.png]]"
    var model: LivePreviewModel { var m = LivePreviewModel.parse(text); m.objectLines = [1, 4]; return m }
    var picture: NSRange { model.lines[1].range }
    var last: NSRange { model.lines[4].range }

    @Test func theCaretRestsAtTheEndOfAnObject() {
        let end = NSMaxRange(picture)
        #expect(model.restingCaret(picture.location, from: 0) == end)           // arriving at its start
        #expect(model.restingCaret(picture.location + 4, from: 0) == end)       // a click in the middle
        #expect(model.restingCaret(picture.location + 4, from: end) == end)     // a click on it while it is selected
        #expect(model.restingCaret(end, from: 0) == end)
        #expect(model.restingCaret(end - 1, from: end) == picture.location - 1) // a step left leaves it, to the line above
        #expect(model.restingCaret(NSMaxRange(picture) + 1, from: end) == NSMaxRange(picture) + 1)   // a step right leaves it too
    }

    @Test func aLineThatIsNotAnObjectKeepsItsCaret() {
        var m = LivePreviewModel.parse(text); m.objectLines = []
        #expect(m.restingCaret(picture.location + 4, from: 0) == picture.location + 4)
    }

    @Test func deletingAnObjectTakesItsLineAndOneBreak() {
        let edit = model.backspace(at: NSMaxRange(picture), in: text)!
        #expect(edit.applied(to: text) == "Intro\n\nBelow\n![[b.png]]")
        #expect(edit.selection == NSRange(location: picture.location, length: 0))
        #expect(model.deleteForward(at: NSMaxRange(picture), in: text) == edit)
    }

    @Test func deletingTheLastLineTakesTheBreakBeforeIt() {
        let edit = model.backspace(at: NSMaxRange(last), in: text)!
        #expect(edit.applied(to: text) == "Intro\n![[a.png]]\n\nBelow")
        #expect(edit.selection == NSRange(location: last.location - 1, length: 0))
    }

    @Test func aLineOfTextIsNotJoinedToAnObjectButSelectsIt() {
        let pre = "Intro\n![[a.png]]\nText"
        var m = LivePreviewModel.parse(pre); m.objectLines = [1]
        let select = m.backspace(at: m.lines[2].range.location, in: pre)!
        #expect(select.range.length == 0 && select.selection == NSRange(location: NSMaxRange(m.lines[1].range), length: 0))
        let above = "Text\n![[a.png]]"
        var n = LivePreviewModel.parse(above); n.objectLines = [1]
        let forward = n.deleteForward(at: NSMaxRange(n.lines[0].range), in: above)!
        #expect(forward.range.length == 0 && forward.selection == NSRange(location: NSMaxRange(n.lines[1].range), length: 0))
    }

    @Test func nothingIsTypedIntoAnObjectButALineBreak() {
        let inside = NSRange(location: NSMaxRange(picture), length: 0)
        #expect(model.blocksEdit(in: inside, replacement: "x"))
        #expect(model.blocksEdit(in: inside, replacement: "pasted\ntext"))
        #expect(!model.blocksEdit(in: inside, replacement: "\n"))
        #expect(!model.blocksEdit(in: inside, replacement: "\n![[c.png]]"))                                // a line break first goes on below
        #expect(model.blocksEdit(in: NSRange(location: picture.location + 2, length: 0), replacement: "\n"))   // not in the middle of it
        #expect(!model.blocksEdit(in: NSRange(location: 2, length: 0), replacement: "x"))                  // elsewhere
        #expect(!model.blocksEdit(in: picture, replacement: "x"))                                         // a selected object is replaced
    }
}

@Suite struct TrailingLineTests {
    @Test func aNoteThatDoesNotEndWithABlankLineGetsOne() {
        let edit = Formatting.trailingBlankLine(in: "Text\n![[a.png]]")!
        #expect(edit.applied(to: "Text\n![[a.png]]") == "Text\n![[a.png]]\n" && edit.selection == NSRange(location: 16, length: 0))
        #expect(Formatting.trailingBlankLine(in: "Text") != nil)
    }

    @Test func aBlankLastLineIsThereAlready() {
        for text in ["", "Text\n", "Text\n\n", "\n"] { #expect(Formatting.trailingBlankLine(in: text) == nil) }
    }
}

@Suite struct EmbedInsertionTests {
    @Test func embedsGoOnLinesOfTheirOwn() {
        func put(_ paths: [String], _ text: String, _ at: Int) -> (String, Int) {
            let edit = Formatting.insertingEmbeds(of: paths, in: text, at: at)
            return (edit.applied(to: text), edit.selection.location)
        }
        #expect(put(["a.png"], "", 0) == ("![[a.png]]", 10))
        #expect(put(["a.png"], "Hello", 5) == ("Hello\n![[a.png]]", 16))                     // at the end of a line
        #expect(put(["a.png"], "Hello\nWorld", 6) == ("Hello\n![[a.png]]\nWorld", 16))        // at the start of one
        #expect(put(["a.png"], "Hello", 2) == ("He\n![[a.png]]\nllo", 13))                    // in the middle of one
        #expect(put(["a.png", "b.pdf"], "x\n\ny", 2) == ("x\n![[a.png]]\n![[b.pdf]]\ny", 2 + 10 + 1 + 10))   // on an empty line: that line is the first embed
        #expect(put(["a.png"], "Hi", 99) == ("Hi\n![[a.png]]", 13))                           // past the end
    }

    @Test func aDropInAnObjectGoesAfterIt() {
        var model = LivePreviewModel.parse("A\n![[a.png]]\nB")
        model.objectLines = [1]
        #expect(model.placeOutsideObject(5) == 12)      // in the object
        #expect(model.placeOutsideObject(2) == 12)      // at its start
        #expect(model.placeOutsideObject(1) == 1)       // elsewhere
    }
}

@Suite struct ImportAttachmentTests {
    @Test func aFileIsCopiedIntoTheAttachmentsFolder() throws {
        let v = ScratchWorkspace(), outside = ScratchWorkspace()
        outside.write("photo.jpg", "pixels")
        let path = try WorkspaceOperations.importAttachment(from: outside.root.appendingPathComponent("photo.jpg"), root: v.root)
        #expect(path == "_attachments/photo.jpg" && v.read(path) == "pixels")
        #expect(outside.exists("photo.jpg"))   // copied, not moved
    }

    @Test func theSameFileTwiceIsKeptOnceAndAnotherWithTheNameIsNumbered() throws {
        let v = ScratchWorkspace(), outside = ScratchWorkspace()
        outside.write("a/photo.jpg", "one"); outside.write("b/photo.jpg", "two")
        let one = outside.root.appendingPathComponent("a/photo.jpg"), two = outside.root.appendingPathComponent("b/photo.jpg")
        #expect(try WorkspaceOperations.importAttachment(from: one, root: v.root) == "_attachments/photo.jpg")
        #expect(try WorkspaceOperations.importAttachment(from: one, root: v.root) == "_attachments/photo.jpg")
        #expect(try WorkspaceOperations.importAttachment(from: two, root: v.root) == "_attachments/photo 2.jpg")
        #expect(v.read("_attachments/photo.jpg") == "one" && v.read("_attachments/photo 2.jpg") == "two")
    }

    @Test func aNameIsMadeFitForALink() throws {
        let v = ScratchWorkspace(), outside = ScratchWorkspace()
        outside.write("a [b] | c#d^e.png", "x")
        #expect(try WorkspaceOperations.importAttachment(from: outside.root.appendingPathComponent("a [b] | c#d^e.png"), root: v.root) == "_attachments/a -b- - c-d-e.png")
    }
}

@Suite struct PreviewTagTests {
    private func tags(_ text: String) -> [String] {
        LivePreviewModel.parse(text).lines.flatMap(\.inlines).filter { $0.kind == .tag }.map { slice(text, $0.range) }
    }

    @Test func aTagIsTheHashAndItsName() {
        #expect(tags("plan #ideas/2026 and #to-do, then #café.") == ["#ideas/2026", "#to-do", "#café"])
        #expect(tags("#start of a line") == ["#start"])
        #expect(tags("- a list item #tagged\n> a quote #quoted\n## Heading #inheading") == ["#tagged", "#quoted", "#inheading"])
        #expect(tags("**bold #inside**") == ["#inside"])
    }

    @Test func thingsThatAreNotTags() {
        #expect(tags("# Heading\n#123 and # alone and C# and a#b and ##double and 100%#1").isEmpty)
        #expect(tags("`#in code`\n```\n#in fence\n```").isEmpty)
        #expect(tags("see [[Note#Heading]] and [[#Heading]] and [text](#anchor) and ![[pic#1.png]]").isEmpty)
        #expect(tags("---\ntags: [a]\n---\n#after").count == 1)
        #expect(tags("---\n# not #a tag here\n---\n").isEmpty)
    }

    @Test func theEditorSeesTheTagsTheSidebarListsAndNoOthers() {
        let text = "---\ntags: [front]\n---\n#one text #Two `#code` [[#Link]] [x](#anchor)\n- #three\n```\n#four\n```\n"
        let drawn = Set(tags(text).map { String($0.dropFirst()).lowercased() })
        #expect(drawn == Set(TagParser.tags(in: text)).subtracting(["front"]))
    }
}

@Suite struct LinkEditingTests {
    private func parts(_ text: String, at location: Int, length: Int = 0) -> Formatting.LinkParts? {
        Formatting.linkParts(in: text, selection: NSRange(location: location, length: length))
    }
    private func sheet(_ text: String, at location: Int) -> Formatting.LinkSheet { Formatting.LinkSheet(text: text, selection: NSRange(location: location, length: 0)) }

    @Test func aLinkIsFoundWhereTheSelectionIsInItsName() {
        let text = "see [the site](https://a.b/c) now"
        #expect(parts(text, at: 8) == Formatting.LinkParts(range: NSRange(location: 4, length: 25), kind: .web, address: "https://a.b/c", name: "the site"))
        #expect(parts(text, at: 5)?.name == "the site")          // at either end of the name
        #expect(parts(text, at: 13)?.name == "the site")
        #expect(parts(text, at: 5, length: 3)?.name == "the site")
        #expect(parts(text, at: 5, length: 27) == nil)          // a selection that goes on out of the link
        #expect(parts(text, at: 0) == nil)
        #expect(parts(text, at: 30) == nil)
        #expect(parts("a **b** c", at: 4) == nil)
    }

    @Test func aNoteLinkHasItsNoteAndItsAlias() {
        #expect(parts("[[Folder/Note#Head|shown]]", at: 20) == Formatting.LinkParts(range: NSRange(location: 0, length: 26), kind: .note, address: "Folder/Note#Head", name: "shown"))
        #expect(parts("[[Note]]", at: 4) == Formatting.LinkParts(range: NSRange(location: 0, length: 8), kind: .note, address: "Note", name: ""))
    }

    @Test func theCaretInALinkIsInTheFormat() {
        let model = LivePreviewModel.parse("a [b](c) d")
        #expect(model.format(at: NSRange(location: 3, length: 0)).link)
        #expect(!model.format(at: NSRange(location: 0, length: 0)).link)
    }

    @Test func theSheetIsForTheLinkTheCaretIsInElseForANewOne() {
        let text = "see [old](https://a.b) now"
        let edit = sheet(text, at: 6)
        #expect(edit.isEditing && edit.name == "old" && edit.address == "https://a.b" && edit.range == NSRange(location: 4, length: 18))
        let insert = sheet(text, at: 1)
        #expect(!insert.isEditing && insert.range == NSRange(location: 1, length: 0) && insert.removing == nil)
        #expect(insert.saving(name: "x", typed: "c.d")?.applied(to: text) == "s[x](https://c.d)ee [old](https://a.b) now")
    }

    @Test func savingAWebLinkRewritesIt() throws {
        let text = "see [old](https://a.b) now"
        let link = sheet(text, at: 6)
        #expect(link.address(typed: "c.d/e") == "https://c.d/e")
        let edit = try #require(link.saving(name: "new", typed: "c.d/e"))
        #expect(edit.applied(to: text) == "see [new](https://c.d/e) now")
        #expect(edit.selection == NSRange(location: 4 + 20, length: 0))
        #expect(link.address(typed: "https://a.b") == "https://a.b")
        #expect(link.address(typed: "two words") == nil && link.saving(name: "x", typed: "two words") == nil)
        #expect(link.address(typed: "  ") == nil)
    }

    @Test func aWebLinkToAPathInTheWorkspaceKeepsItsAddress() {
        #expect(sheet("[f](Folder/file.pdf)", at: 1).address(typed: "Folder/file.pdf") == "Folder/file.pdf")
    }

    @Test func savingANoteLinkRewritesItAndKeepsItsKind() {
        let text = "a [[Old|x]] b"
        let link = sheet(text, at: 8)
        #expect(link.address(typed: "Folder/New#H") == "Folder/New#H")
        #expect(link.address(typed: "a|b") == nil && link.address(typed: "") == nil)
        #expect(link.saving(name: "y [z]|", typed: "New")?.applied(to: text) == "a [[New|y (z)/]] b")
        #expect(link.saving(name: "  ", typed: "New")?.applied(to: text) == "a [[New]] b")
    }

    @Test func removingALinkLeavesItsName() {
        #expect(sheet("a [name](https://a.b) b", at: 4).removing?.applied(to: "a [name](https://a.b) b") == "a name b")
        #expect(sheet("a [[Note]] b", at: 5).removing?.applied(to: "a [[Note]] b") == "a Note b")
    }
}

@Suite struct LinkElisionTests {
    private let long = String(repeating: "abcdefghij", count: 5)      // 50 characters

    @Test func aNameOverTheLimitIsCutAfterItsFirstCharacters() throws {
        let text = "[\(long)](https://a.b) and [[\(long)]] and [short](https://a.b)"
        let inlines = LivePreviewModel.parse(text).lines[0].inlines
        #expect(inlines.count == 3)
        let web = try #require(inlines[0].elision)
        #expect(web.location == 1 + PreviewInline.chipLimit - 1 && NSMaxRange(web) == NSMaxRange(inlines[0].content))
        let note = try #require(inlines[1].elision)
        #expect(note.location == inlines[1].content.location + PreviewInline.chipLimit - 1)
        #expect(inlines[2].elision == nil)
    }

    @Test func aNameOfTheLimitIsNotCut() {
        let text = "[\(String(repeating: "x", count: PreviewInline.chipLimit))](u) [\(String(repeating: "x", count: PreviewInline.chipLimit + 1))](u)"
        let inlines = LivePreviewModel.parse(text).lines[0].inlines
        #expect(inlines[0].elision == nil && inlines[1].elision != nil)
    }

    @Test func aCharacterIsNotSplit() throws {
        let name = String(repeating: "a", count: PreviewInline.chipLimit - 2) + "👨‍👩‍👧" + "tail"
        let text = "[\(name)](u)"
        let inline = LivePreviewModel.parse(text).lines[0].inlines[0]
        let cut = try #require(inline.elision)
        #expect((text as NSString).rangeOfComposedCharacterSequence(at: cut.location).location == cut.location)
    }

    @Test func theCaretSkipsWhatIsCutOnlyWhileLinksAreCut() throws {
        let text = "[\(long)](u) x"
        var model = LivePreviewModel.parse(text)
        let inline = model.lines[0].inlines[0]
        let cut = try #require(inline.elision)
        #expect(model.restingCaret(cut.location + 3, from: 0) == cut.location + 3)             // not cut: the caret rests in the name
        model.elidesLinks = true
        #expect(model.restingCaret(cut.location + 3, from: 0) == NSMaxRange(inline.range))      // cut: out of what shows no more
        #expect(model.restingCaret(cut.location + 3, from: cut.location + 4) == cut.location - 1)
    }

    @Test func backspaceAfterAChipSelectsItAndTheNextOneDeletesIt() throws {
        for text in ["see [a link](https://example.com)", "see [[A Note]]", "[\(long)](u)"] {
            var model = LivePreviewModel.parse(text)
            let inline = try #require(model.lines[0].inlines.first)
            let end = NSMaxRange(inline.range)
            #expect(model.backspace(at: end, in: text)?.selection != inline.range)      // not chips yet: a character goes, as it does from any text
            model.elidesLinks = true
            let edit = try #require(model.backspace(at: end, in: text))
            #expect(edit.replacement.isEmpty && edit.range.length == 0)      // nothing is taken away yet
            #expect(edit.selection == inline.range)      // the whole link, markers and all, is selected: the next Backspace deletes it as any selection
        }
    }

    @Test func backspaceElsewhereIsNotAffectedByChips() throws {
        let text = "[a link](u) and **bold**"
        var model = LivePreviewModel.parse(text)
        model.elidesLinks = true
        let bold = try #require(model.lines[0].inlines.last)
        #expect(model.backspace(at: NSMaxRange(bold.range), in: text)?.selection != bold.range)      // only a link is a chip
        #expect(model.backspace(at: 3, in: text) == nil)      // inside the name, as before
    }
}
