import Testing
import Foundation
@testable import NoahOSCore

/// A parse again after an edit (`LivePreviewModel.reparsed`) is the parse of the whole text, whatever the edit: random notes made of everything the preview reads (frontmatter,
/// code blocks, tables, lists, links, line endings of both kinds) and random edits, which open and close blocks, break tables and cut what is between lines.
@Suite struct LivePreviewIncrementalTests {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private static let lines = [
        "# A heading", "## Another **bold** one", "###### Deep", "####### not a heading", "", "", "", "   ", "\t", "plain words", "text with `code`, *italic*, ~~strike~~, ==mark== and #tag",
        "a [[Linked#Heading|alias]] and a [web](https://example.com) and ![[picture.png|300]] and ![alt|200](other.png)", "- bullet", "  - nested bullet", "* star", "+ plus",
        "1. one", "2) two", "- [ ] task", "- [x] done", "> quote", "> > deeper", "---", "***", "___", "```", "```swift", "~~~", "````", "let x = 1", "    indented",
        "| a | b |", "| --- | --- |", "| 1 | 2 |", "|x|", "a | b", "---", "title: Note", "tags: [a, b]", "related: \"[[Other]]\"", "...", "**unclosed", "`unclosed", "a\\*b", "😀 emoji é",
    ]
    private static let insertions = ["a", "x y", "\n", "\n\n", "\r\n", "```", "~~~", "---", "|", "| --- |", "**", "*", "`", "# ", "## ", "> ", "- ", "- [ ] ", " ", "\t", "[[x]]", "![[p.png]]", "#t", "é", "😀", "", ""]

    private static func note(_ random: inout Generator) -> String {
        var rows: [String] = []
        if Int.random(in: 0..<3, using: &random) == 0 { rows += ["---", "title: Frontmatter", "tags: [x]", Bool.random(using: &random) ? "---" : "text"] }
        for _ in 0..<Int.random(in: 1...60, using: &random) { rows.append(lines.randomElement(using: &random)!) }
        return rows.joined(separator: Int.random(in: 0..<5, using: &random) == 0 ? "\r\n" : "\n")
    }

    /// An edit of `text`: a range taken out, a string put in, on whole characters.
    private static func edit(_ text: String, _ random: inout Generator) -> (text: String, edited: NSRange) {
        let ns = text as NSString
        let location = ns.length == 0 ? 0 : ns.rangeOfComposedCharacterSequence(at: min(Int.random(in: 0...ns.length, using: &random), ns.length - 1)).location
        var end = location
        for _ in 0..<[0, 0, 0, 1, 1, 2, 5, 12, 40].randomElement(using: &random)! where end < ns.length { end = NSMaxRange(ns.rangeOfComposedCharacterSequence(at: end)) }
        let inserted = insertions.randomElement(using: &random)!
        let result = ns.replacingCharacters(in: NSRange(location: location, length: end - location), with: inserted)
        return (result, NSRange(location: location, length: (inserted as NSString).length))
    }

    @Test func aParseAfterAnEditIsTheParseOfTheWholeText() {
        var random = Generator(state: 2026)
        var spliced = 0, total = 0
        for _ in 0..<600 {
            var text = Self.note(&random)
            var model = LivePreviewModel.parse(text)
            for step in 0..<25 {
                let (next, edited) = Self.edit(text, &random)
                let whole = LivePreviewModel.parse(next)
                if let part = model.spliced(next, edited: edited) {
                    spliced += 1
                    #expect(part == whole, "step \(step): \(String(reflecting: text)) -> \(String(reflecting: next)) (edited \(edited))")
                    if part != whole { return }
                }
                total += 1
                model = model.reparsed(next, edited: edited)
                #expect(model == whole)
                text = next
            }
        }
        // most edits are read again where they are: the others (those that open or close what runs on) are parsed whole
        #expect(Double(spliced) / Double(total) > 0.6, "\(spliced) of \(total)")
    }

    @Test func anEditInOneParagraphReadsOnlyThatParagraph() throws {
        let text = (1...300).map { "## Section \($0)\n\nA paragraph with **bold** and a [[link]].\nAnd a second line.\n" }.joined(separator: "\n")
        let ns = text as NSString
        let model = LivePreviewModel.parse(text)
        let at = ns.range(of: "Section 150").upperBound
        let next = ns.replacingCharacters(in: NSRange(location: at, length: 0), with: "x")
        let part = try #require(model.spliced(next, edited: NSRange(location: at, length: 1)))
        #expect(part == LivePreviewModel.parse(next))
        #expect(part.lines.count == model.lines.count)
    }
}
