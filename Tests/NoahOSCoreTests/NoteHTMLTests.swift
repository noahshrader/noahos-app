import Testing
import Foundation
@testable import NoahOSCore

/// A note written as a page to print (`NoteHTML`).
@Suite struct NoteHTMLTests {
    /// What is inside `<main>`: the note's own text as HTML.
    private func body(_ text: String, title: String = "Note", assets: NoteHTML.Assets = NoteHTML.Assets()) -> String {
        let page = NoteHTML.document(title: title, source: NoteHTML.Source(text), assets: assets)
        let start = page.range(of: "<main>")!.upperBound, end = page.range(of: "</main>")!.lowerBound
        return String(page[start..<end])
    }

    @Test func theTitleHeadsThePageAndIsEscaped() {
        let page = NoteHTML.document(title: "Q&A <draft>", source: NoteHTML.Source("Hello"))
        #expect(page.contains("<header><h1 class=\"title\">Q&amp;A &lt;draft&gt;</h1></header>"))
        #expect(page.contains("<title>Q&amp;A &lt;draft&gt;</title>"))
    }

    @Test func linesOfProseAreOneParagraphWithTheirBreaksAndABlankLineStartsAnother() {
        #expect(body("one\ntwo\n\nthree") == "<p>one<br>two</p><p>three</p>")
        #expect(body("") == "")
    }

    @Test func headingsKeepTheirLevelAndTheirInlineElements() {
        #expect(body("## A **bold** word") == "<h2>A <strong>bold</strong> word</h2>")
        #expect(body("###### Six") == "<h6>Six</h6>")
    }

    @Test func aFirstHeadingThatRepeatsTheTitleIsNotPrintedTwice() {
        #expect(body("# My Plan\nText", title: "My Plan") == "<p>Text</p>")
        #expect(body("# my  plan\nText", title: "My Plan") == "<h1>my  plan</h1><p>Text</p>")      // not the same words
        #expect(body("# MY PLAN\nText", title: "My Plan") == "<p>Text</p>")                          // case does not matter
        #expect(body("Intro\n# My Plan", title: "My Plan") == "<p>Intro</p><h1>My Plan</h1>")        // only the first thing in the note
        #expect(body("# My Plan\n# My Plan", title: "My Plan") == "<h1>My Plan</h1>")                // only once
    }

    @Test func theFrontmatterIsLeftOut() {
        #expect(body("---\ntags: [a]\nstatus: done\n---\nText") == "<p>Text</p>")
        #expect(body("---\nnot: [valid\n---\nText") == "<p>Text</p>")
    }

    @Test func inlineElementsNestAndTextIsEscaped() {
        #expect(body("**bold _and italic_**") == "<p><strong>bold <em>and italic</em></strong></p>")
        #expect(body("~~gone~~ and ==marked==") == "<p><del>gone</del> and <mark>marked</mark></p>")
        #expect(body("a < b & `<tag>` > c") == "<p>a &lt; b &amp; <code>&lt;tag&gt;</code> &gt; c</p>")
        #expect(body("`**not bold**`") == "<p><code>**not bold**</code></p>")
        #expect(body("a \\* star") == "<p>a * star</p>")
        #expect(body("#project and text") == "<p><span class=\"tag\">#project</span> and text</p>")
    }

    @Test func webLinksAreLinksAndLinksInsideTheWorkspaceAreTheirWords() {
        #expect(body("[site](https://example.com/a?b=1&c=2)") == "<p><a href=\"https://example.com/a?b=1&amp;c=2\">site</a></p>")
        #expect(body("[mail](mailto:a@b.co)") == "<p><a href=\"mailto:a@b.co\">mail</a></p>")
        #expect(body("[note](Folder/Note.md)") == "<p><span class=\"wiki\">note</span></p>")
        #expect(body("[x](javascript:void)") == "<p><span class=\"wiki\">x</span></p>")
        #expect(body("see [[Other Note]] and [[Other Note|the other]]") == "<p>see <span class=\"wiki\">Other Note</span> and <span class=\"wiki\">the other</span></p>")
        #expect(body("[[Plan#Goals]]") == "<p><span class=\"wiki\">Plan › Goals</span></p>")
    }

    @Test func bulletsNumbersAndTasksNestByIndentation() {
        #expect(body("- one\n- two") == "<ul><li>one</li><li>two</li></ul>")
        #expect(body("- one\n    - inner\n- two") == "<ul><li>one<ul><li>inner</li></ul></li><li>two</li></ul>")
        #expect(body("3. three\n4. four") == "<ol start=\"3\"><li>three</li><li>four</li></ol>")
        #expect(body("1. a\n2. b") == "<ol><li>a</li><li>b</li></ol>")
        #expect(body("- [ ] open\n- [x] done") == "<ul><li class=\"task\"><span class=\"box\"></span>open</li><li class=\"task\"><span class=\"box done\"></span>done</li></ul>")
        #expect(body("- a\n1. b") == "<ul><li>a</li></ul><ol><li>b</li></ol>")
    }

    @Test func aListGoesOnAcrossBlankLinesAndIndentedLinesAreMoreOfTheItem() {
        #expect(body("- a\n\n- b") == "<ul><li>a</li><li>b</li></ul>")
        #expect(body("- a\n\ntext") == "<ul><li>a</li></ul><p>text</p>")
        #expect(body("- a\n    more of a\n- b") == "<ul><li>a<br>more of a</li><li>b</li></ul>")
        #expect(body("- a\nnot of the list") == "<ul><li>a</li></ul><p>not of the list</p>")
    }

    @Test func quotesNestAndAnEmptyQuoteLineEndsTheParagraph() {
        #expect(body("> one\n> two") == "<blockquote><p>one<br>two</p></blockquote>")
        #expect(body("> one\n>\n> two") == "<blockquote><p>one</p><p>two</p></blockquote>")
        #expect(body("> a\n> > b\n> c") == "<blockquote><p>a</p><blockquote><p>b</p></blockquote><p>c</p></blockquote>")
    }

    @Test func codeIsWrittenAsItIsAndRulesAreRules() {
        #expect(body("```swift\nlet a = 1 < 2\n  indented\n```") == "<pre><code>let a = 1 &lt; 2\n  indented</code></pre>")
        #expect(body("```\n```") == "<pre><code></code></pre>")
        #expect(body("```\nnever closed\nstill code") == "<pre><code>never closed\nstill code</code></pre>")
        #expect(body("a\n\n---\n\nb") == "<p>a</p><hr><p>b</p>")
        #expect(body("```\n# not a heading\n- not a list\n```") == "<pre><code># not a heading\n- not a list</code></pre>")
    }

    @Test func aTableHasItsHeaderAlignmentAndInlineCells() {
        let html = body("| Name | Qty |\n| :-- | --: |\n| **Tea** | 2 |\n| a\\|b | [[Note]] |")
        #expect(html.hasPrefix("<table><thead><tr><th>Name</th><th style=\"text-align:right\">Qty</th></tr></thead><tbody>"))
        #expect(html.contains("<td><strong>Tea</strong></td><td style=\"text-align:right\">2</td>"))
        #expect(html.contains("<td>a|b</td><td style=\"text-align:right\"><span class=\"wiki\">Note</span></td>"))
        #expect(body("| a |\n| - |\n| b<br>c |").contains("<td>b<br>c</td>"))
        #expect(body("before\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nafter").hasPrefix("<p>before</p><table>"))
        #expect(body("before\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\nafter").hasSuffix("</table><p>after</p>"))
    }

    @Test func embeddedFilesAreWhatTheAssetsSayTheyAre() {
        let picture = EmbedRef(raw: "pic.png", kind: .wiki), file = EmbedRef(raw: "_attachments/Report.pdf", kind: .wiki)
        let assets = NoteHTML.Assets(embeds: [picture: .picture(src: "data:image/png;base64,AAA"), file: .file(name: "Report.pdf")])
        #expect(body("![[pic.png]]", assets: assets) == "<figure><img src=\"data:image/png;base64,AAA\" alt=\"pic.png\"></figure>")
        #expect(body("![[pic.png|300]]", assets: assets) == "<figure><img src=\"data:image/png;base64,AAA\" alt=\"pic.png\" style=\"width:300px\"></figure>")
        #expect(body("![[_attachments/Report.pdf]]", assets: assets) == "<figure><span class=\"chip\">Report.pdf</span></figure>")
        #expect(body("![[gone.jpg]]", assets: assets) == "<figure><span class=\"chip missing\">gone.jpg</span></figure>")      // no asset: not in the workspace
        #expect(body("text ![[pic.png]] more", assets: assets) == "<p>text <img src=\"data:image/png;base64,AAA\" alt=\"pic.png\"> more</p>")
        #expect(NoteHTML.Source("![[pic.png]]\n![alt](_attachments/b.jpg) ![[pic.png]] ![w](https://e.com/i.png)\n![[Other Note]]").embeds
                == [picture, EmbedRef(raw: "_attachments/b.jpg", kind: .markdown), EmbedRef(raw: "Other Note", kind: .wiki)])
    }

    @Test func aDiagramIsItsPictureWhenThereIsOneAndCodeWhenThereIsNot() {
        let note = "```mermaid\ngraph TD\n  A-->B\n```"
        #expect(NoteHTML.Source(note).diagrams == ["graph TD\n  A-->B"])
        let assets = NoteHTML.Assets(diagrams: ["graph TD\n  A-->B": NoteHTML.Diagram(src: "data:image/png;base64,BBB", width: 240)])
        #expect(body(note, assets: assets) == "<figure class=\"diagram\"><img src=\"data:image/png;base64,BBB\" alt=\"Diagram\" style=\"width:240px\"></figure>")
        #expect(body(note) == "<pre><code>graph TD\n  A--&gt;B</code></pre>")
    }

    @Test func everyBlockCanFollowAnotherWithoutLosingWhatIsBetween() {
        let note = "# Title\nintro\n\n## Part\n- a\n- b\n\n> q\n\n```\nc\n```\n\n| h |\n| - |\n| v |\n\n---\n\nend"
        #expect(body(note, title: "Title") == "<p>intro</p><h2>Part</h2><ul><li>a</li><li>b</li></ul><blockquote><p>q</p></blockquote><pre><code>c</code></pre>"
                + "<table><thead><tr><th>h</th></tr></thead><tbody><tr><td>v</td></tr></tbody></table><hr><p>end</p>")
    }

    @Test func theStyleKeepsAPageWhiteAndDoesNotBreakWhatShouldNotBeBroken() {
        let css = NoteHTML.stylesheet
        #expect(css.contains("background:#fff") && css.contains("print-color-adjust:exact"))
        #expect(css.contains("break-after:avoid") && css.contains("break-inside:avoid"))
        #expect(css.contains("h1{") && css.contains("h6{"))
    }

    @Test func aLongNoteIsMadeQuickly() {
        let note = (1..<4000).map { "## Heading \($0)\nA line with **bold**, [[a link]], `code` and #tag.\n- item \($0)\n    - inner" }.joined(separator: "\n\n")
        let start = Date()
        let page = NoteHTML.document(title: "Long", source: NoteHTML.Source(note))
        #expect(page.contains("Heading 3999"))
        #expect(Date().timeIntervalSince(start) < 5)
    }
}
