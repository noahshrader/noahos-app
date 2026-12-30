import Testing
import Foundation
@testable import NoahOSCore

/// Clean Up Formatting, on invented notes. The cases are the plugin's own, with other words.
@Suite struct FormatCleanupTests {
    private func cleaned(_ text: String) -> String {
        switch FormatCleanup.clean(text) {
        case .cleaned(let result): result
        case .unchanged: text
        case .declined: "DECLINED"
        }
    }

    @Test func headingsAreLeveledAndLoseTheirColonsAndBold() {
        let input = "# One\n#### Words to use:\n- Kind\n### Three\n## **Quarterly Plan**\n#### __Bold title__\n"
        #expect(cleaned(input) == "### One\n#### Words to use\n- Kind\n### Three\n### Quarterly Plan\n#### Bold title")   // no blank line follows a heading, not even the end of the note
    }

    @Test func headingsAreOnTheThreeLevelsTheControlsOffer() {
        let input = "# One\n## Two\n### Three\n#### Four\n##### Five\n###### Six\n"
        #expect(cleaned(input) == "### One\n### Two\n### Three\n#### Four\n##### Five\n##### Six")
    }

    @Test func blankLinesNextToHeadingsGoButProseStaysApart() {
        let input = "### Plan\n\n#### What went well?\n\nThe launch.\n\n#### What next?\n\nHire.\n"
        #expect(cleaned(input) == "### Plan\n#### What went well?\nThe launch.\n#### What next?\nHire.\n")
    }

    @Test func blankLinesAtTheTopGoAndFrontmatterIsLeftAlone() {
        #expect(cleaned("\n\n### Daily\nFirst.\n") == "### Daily\nFirst.\n")
        #expect(cleaned("\n\n---\ntitle: Daily\ntags:\n  - log\n---\n\n### Daily\nFirst.\n") == "---\ntitle: Daily\ntags:\n  - log\n---\n### Daily\nFirst.\n")
        #expect(cleaned("---\ntitle: Daily\n---\n\n\nFirst.\n") == "---\ntitle: Daily\n---\nFirst.\n")
        #expect(cleaned("\u{FEFF}\n\u{A0} \nFirst.\n") == "First.\n")
    }

    @Test func propertiesAreNeverCleanedWhateverTheirFenceLooksLike() {
        // Each is frontmatter to the editor (`MarkdownBlocks`), so each is left as written, a list in it included, and only the note under it is cleaned.
        let fences = ["---\ntitle: A\ntags:\n - a\n - b\n  ---\n\n# Body\n",      // an indented closing fence
                      "---\ntitle: A\ntags:\n  - a\n  - b\n...\n\n# Body\n",      // closed by `...`
                      "---\ntitle: A\n----\ntags:\n  - a\n---\n\n# Body\n",      // a line of dashes inside
                      "---\ntitle: A\ntags:\n  - a\n---\n\n# Body\n"]
        for note in fences {
            let front = MarkdownBlocks.scan(note).frontmatter.map { (note as NSString).substring(with: $0) }
            #expect(front != nil)
            let result = cleaned(note)
            #expect(result.hasPrefix((front ?? "") + "\n### Body"), "\(note.debugDescription) became \(result.debugDescription)")      // the heading under it is cleaned, the properties are not
            #expect(MarkdownBlocks.scan(result).frontmatter.map { (result as NSString).substring(with: $0) } == front)
        }
    }

    @Test func propertiesThatSmartPunctuationRewroteAreRestored() {
        let smart = "\u{2014}\nsource: \u{201C}ChatGPT\u{201D}\ntags:\n  - a\n\u{2014}\nNot a fence \u{201C}here\u{201D}\n"
        let expected = "---\nsource: \"ChatGPT\"\ntags:\n  - a\n---\nNot a fence \u{201C}here\u{201D}\n"
        #expect(FormatCleanup.clean(smart) == .cleaned(expected))
        #expect(MarkdownBlocks.scan(expected).frontmatter != nil)
        #expect(cleaned("\u{FEFF}\u{2014}\nkind: fact\n\u{2014}\nText\n") == "\u{FEFF}---\nkind: fact\n---\nText\n")
    }

    @Test func aNoteThatOnlyOpensWithAnEmDashIsNotRestored() {
        // The lines between are not properties, or nothing closes them: it is text, and its dashes and quotes are its own.
        for note in ["\u{2014}\nSome \u{201C}text\u{201D}\n\u{2014}\n", "\u{2014}\nkey: \u{201C}v\u{201D}\n", "\u{2014}\n\u{2014}\nkey: v\n", "\u{2014} a\nkey: v\n\u{2014}\n"] {
            #expect(!cleaned(note).hasPrefix("---"), "\(note.debugDescription)")
        }
    }

    @Test func aBoldLabelBeforeProseIsAHeadingButNotBeforeAList() {
        #expect(cleaned("### Top\n**Notes**\nSome prose.\n") == "### Top\n#### Notes\nSome prose.\n")
        #expect(cleaned("### Top\n**Notes**\n- one\n") == "### Top\n**Notes**\n- one\n")
    }

    @Test func plainLabelsStayPlain() {
        let input = "### Retreat\nAgenda\n- Plan\n- Risks\n"
        #expect(FormatCleanup.clean(input) == .unchanged)
    }

    @Test func listsAreTightAndOrdered() {
        #expect(cleaned("Priorities\n\n1. Fix it\n\n2. Check it\n\n3. Ship it\n\nNext paragraph.\n") == "Priorities\n1. Fix it\n2. Check it\n3. Ship it\n\nNext paragraph.\n")
        #expect(cleaned("- a\n    • b\n") == "- a\n    - b\n")
        #expect(cleaned("* one\n+ two\n• three\n") == "- one\n- two\n- three\n")
    }

    @Test func indentationThatIsNotNestingGoesAndNestingStays() {
        let input = ["- Includes:", "    ", "    - three assets", "        ", "    - two audits", "        - with reports", "- Tabbed:", "\t- first", "\t- second", ""].joined(separator: "\n")
        let expected = ["- Includes:", "    - three assets", "    - two audits", "        - with reports", "- Tabbed:", "\t- first", "\t- second", ""].joined(separator: "\n")
        #expect(cleaned(input) == expected)
        #expect(cleaned("### How\n - Audit\n - Retest\n- Reports\n  - Same\n") == "### How\n- Audit\n- Retest\n- Reports\n  - Same\n")
        #expect(cleaned("> - a\n>     - b\n") == "> - a\n>     - b\n")
    }

    @Test func anIndentedCodeBlockOfListLikeLinesIsLeftAlone() {
        let input = "Paragraph\n\n    - this is code\n    - more code\n"
        #expect(FormatCleanup.clean(input) == .unchanged)
    }

    @Test func fencedCodeIsNeverTouched() {
        let input = "Before.\n\n### Parts\n\n```\n┌────┐\n│ box │   \n└────┘\n```\n\nAfter.\n"
        #expect(cleaned(input) == "Before.\n### Parts\n```\n┌────┐\n│ box │   \n└────┘\n```\n\nAfter.\n")
    }

    @Test func mathAndCodeInOneNoteAreBothPutBackAsTheyWere() {
        let input = "### Proof\n\n$$ x = $1 + $& $$\n\n```\ncost = $$ 5\n```\n\n> [!note] Keep\n> Say $5.\n\nEnd.\n"
        #expect(cleaned(input) == "### Proof\n$$ x = $1 + $& $$\n\n```\ncost = $$ 5\n```\n\n> [!note] Keep\n> Say $5.\n\nEnd.\n")
    }

    @Test func manyProtectedBlocksAreNotMixedUp() {
        let blocks = (0..<12).map { "```\nblock \($0)   \n```" }.joined(separator: "\n\nProse \n\n")
        let output = cleaned("### T\n\n" + blocks + "\n")
        for n in 0..<12 { #expect(output.contains("```\nblock \(n)   \n```")) }
    }

    @Test func tablesAreRepairedAndTheirBlankLinesGo() {
        let wrapped = "Newest area\n|Product|Audience|What it does|\n|---|---|---|\n|Alpha|Agencies|Automated drone\nresponse to calls, there before officers.|\n|Beta|Private|Drone-based site\nsecurity for warehouses and campuses.|\n\n#### Software\n"
        #expect(cleaned(wrapped) == "Newest area\n\n| Product | Audience | What it does |\n| --- | --- | --- |\n| Alpha | Agencies | Automated drone response to calls, there before officers. |\n| Beta | Private | Drone-based site security for warehouses and campuses. |\n#### Software")
        #expect(cleaned("### Snapshot\n\n| Metric | Value |\n| --- | --- |\n| Revenue | Growing |\n\nNext paragraph.\n")
                == "### Snapshot\n| Metric | Value |\n| --- | --- |\n| Revenue | Growing |\nNext paragraph.\n")
        #expect(cleaned("|a|b|\n|:---|---:|\n|1|2|\n") == "| a | b |\n| :--- | ---: |\n| 1 | 2 |")
    }

    @Test func aDelimiterRowTurnedIntoDashesBySmartPunctuationIsWrittenBackAsATable() {
        let smartened = "### Personal\n| Competitor | What they focus on |\n| — | — |\n| [A](https://a.app/) | Nearby friends. |\n### Next"
        #expect(cleaned(smartened) == "### Personal\n| Competitor | What they focus on |\n| --- | --- |\n| [A](https://a.app/) | Nearby friends. |\n### Next")
        #expect(cleaned("| a | b |\n| :– | –: |\n| 1 | 2 |") == "| a | b |\n| :--- | ---: |\n| 1 | 2 |")      // an en dash, with alignments
        #expect(cleaned("| a | b |\n| -- | - |\n| 1 | 2 |") == "| a | b |\n| --- | --- |\n| 1 | 2 |")      // fewer than three hyphens is a delimiter, as the editor reads it
        #expect(cleaned("A — B and — C") == "A — B and — C")      // a dash in text is not a table
    }

    @Test func aTableThatStartsWithDataGetsAMadeUpHeader() {
        let input = "How we measure:\n\n| **Time to Value** | The “aha moment”: how quickly customers see the value of the product.\n\nQuestions:\n\n1. What are they?\n2. How long?\n3. Who gets there? |\n| --- | --- |\n| **Success** | Whether people finish a task. |\n"
        let output = cleaned(input)
        #expect(output.contains("| Metric | Description |"))
        #expect(output.contains("| **Time to Value** | The “aha moment”"))
        #expect(output.contains("| **Success** | Whether people finish a task. |"))
    }

    @Test func htmlFromTheWebBecomesMarkdown() {
        let aside = "### Value\n\nThe lens.\n\n<aside>  \n<img src=\"/icons/view_gray.svg\" alt=\"/icons/view_gray.svg\" width=\"40px\" /> **Fit**\n\nDesign serves the target customers.\n\n---\n\nHow we measure:\n\n|**Signups**|People that sign up and use it.|\n|---|---|\n|**Upgrades**|People that leave the free plan.|\n|</aside>||\n"
        let output = cleaned(aside)
        #expect(output.contains("\n#### Fit\n") && !output.contains("view_gray") && !output.contains("aside>"))
        #expect(output.contains("| **Signups** | People that sign up and use it. |"))
        #expect(output.contains("| **Upgrades** | People that leave the free plan. |"))

        let table = "# Metrics\n\n<section>\n<h3>Function</h3>\n<p>Design is easy to use.</p>\n<table>\n  <tr><th>Metric</th><th>Meaning</th></tr>\n  <tr><td>Success</td><td>Whether a task is done.</td></tr>\n</table>\n</section>\n"
        let converted = cleaned(table)
        #expect(converted.contains("\n### Function\n"))
        #expect(converted.contains("| Metric | Meaning |\n| --- | --- |\n| Success | Whether a task is done. |"))
        #expect(!converted.contains("<"))
    }

    @Test func headingsNeverKeepBoldAndInlineHtmlBecomesMarkdown() {
        #expect(cleaned("## **Quarterly**\n<h3><strong>From HTML</strong></h3>\n") == "### Quarterly\n### From HTML")
        #expect(cleaned("Some <b>bold</b>   text\n") == "Some **bold** text\n")
        #expect(cleaned("A <a href=\"https://example.com/x\">link</a>, <em>soft</em>, <code>a &amp;&amp; b</code> &#8211; &hellip;\n") == "A [link](https://example.com/x), _soft_, `a && b` – …\n")
        #expect(cleaned("Intro\n\n    <strong>Fit</strong> matters\n").contains("\n**Fit** matters\n"))
    }

    @Test func autolinksAreNotHtml() {
        let output = cleaned("- Parent\n    <https://example.com/a> continuation\n\nMail <someone@example.com> today.\n")
        #expect(output.contains("\n    <https://example.com/a> continuation\n") && output.contains("\nMail <someone@example.com> today.\n"))
    }

    @Test func trailingSpacesAndExtraBlankLinesGo() {
        #expect(cleaned("One   \n\n\n\nTwo\t\n\n\n") == "One\n\nTwo\n")
    }

    @Test func aCheckedAndAnOpenTaskKeepTheirState() {
        #expect(FormatCleanup.clean("- [ ] open\n- [x] done\n") == .unchanged)
    }

    @Test func aNoteThatIsAlreadyCleanIsUnchanged() {
        #expect(FormatCleanup.clean("### Title\nText.\n- one\n- two\n") == .unchanged)
        #expect(FormatCleanup.clean("") == .unchanged)
    }

    @Test func cleaningIsIdempotent() {
        let input = "\n# Title\n\n**Label**\n\n* a\n\n   * b\n\n<h3>Head</h3>\n|a|b|\n|-|-|\n"
        let once = cleaned(input)
        #expect(FormatCleanup.clean(once) == .unchanged)
    }

    // MARK: The safety check

    @Test func theCheckRefusesWhatChangesALine() {
        #expect(!FormatCleanup.preservesContent("### Feedback\n- Keep this\n", "### Feedback\n"))
        #expect(!FormatCleanup.preservesContent("1. First\n2. Second\n", "- First\n- Second\n"))
        #expect(!FormatCleanup.preservesContent("### Focus\nValues.\n", "Focus\nValues.\n"))
        #expect(!FormatCleanup.preservesContent("- a\n    - b\n", "- a\n- b\n"))
    }

    @Test func theCheckComparesNestingNotSpacing() {
        #expect(FormatCleanup.preservesContent(" - a\n- b\n", "- a\n- b\n"))
        #expect(!FormatCleanup.preservesContent("- a\n  - b\n", "- a\n- b\n"))
    }

    // MARK: Files

    @Test func aNoteOnDiskIsCleanedAndOneAlreadyCleanIsNotWritten() throws {
        let workspace = ScratchWorkspace()
        let url = workspace.write("Note.md", "\n# Title\n\n* one\n")
        #expect(try FormatCleanup.cleanUp(fileAt: url) == .cleaned("### Title\n- one\n"))
        #expect(workspace.read("Note.md") == "### Title\n- one\n")
        #expect(try FormatCleanup.cleanUp(fileAt: url) == .unchanged)
    }

    @Test func aNoteThatCannotBeEditedIsLeftAlone() throws {
        let workspace = ScratchWorkspace()
        let url = workspace.write("Windows.md", "# Title\r\n\r\n\r\ntext\r\n")
        #expect(throws: OperationError.self) { try FormatCleanup.cleanUp(fileAt: url) }
        #expect(workspace.read("Windows.md") == "# Title\r\n\r\n\r\ntext\r\n")
    }

    // MARK: A change to the text

    @Test func theEditReplacesOnlyWhatDiffersAndKeepsTheCaretWhereItWas() throws {
        let old = "### Title\n\n\n- one\n- two\n", new = "### Title\n- one\n- two\n"
        let edit = try #require(TextEdit.diff(from: old, to: new, keeping: NSRange(location: 22, length: 0)))
        #expect(edit.applied(to: old) == new)
        #expect(edit.range.length < (old as NSString).length)
        #expect(edit.selection == NSRange(location: 22 - 2, length: 0))   // the caret was past the change: it moves back by what was removed
        #expect(TextEdit.diff(from: old, to: old, keeping: NSRange(location: 0, length: 0)) == nil)
    }

    @Test func theEditNeverSplitsACharacter() throws {
        let old = "a😀b😀c\n\n\nd", new = "a😀b😀c\n\nd"
        let edit = try #require(TextEdit.diff(from: old, to: new, keeping: NSRange(location: 0, length: 0)))
        #expect(edit.applied(to: old) == new)
        let swapped = try #require(TextEdit.diff(from: "x😀", to: "x😁", keeping: NSRange(location: 0, length: 0)))
        #expect(swapped.applied(to: "x😀") == "x😁")
    }
}
