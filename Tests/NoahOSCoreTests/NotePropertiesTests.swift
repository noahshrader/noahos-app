import Testing
import Foundation
@testable import NoahOSCore

@Suite struct NotePropertiesTests {
    private func parse(_ yaml: String) -> [NoteProperty]? { NoteProperties.parse(yaml) }

    @Test func aNotesFrontmatterAsItIsWritten() throws {
        let yaml = """
        description: "How model post-training translates user feedback, expert design judgment, and safety goals."
        type: "video"
        source_url: "https://www.youtube.com/watch?v=fWtz2rP38vs"
        created: "2026-12-15"
        tags:
         - "ai"
         - "product-design"
        """
        let properties = try #require(parse(yaml))
        #expect(properties.map(\.name) == ["Description", "Type", "URL", "Created", "Tags"])
        #expect(properties[0].value == .text("How model post-training translates user feedback, expert design judgment, and safety goals."))
        #expect(properties[2].value == .text("https://www.youtube.com/watch?v=fWtz2rP38vs"))
        #expect(properties[4].value == .tags(["ai", "product-design"]))
        guard case .date(let date, let hasTime) = properties[3].value else { Issue.record("not a date"); return }
        #expect(!hasTime && Calendar.current.dateComponents([.year, .month, .day], from: date) == DateComponents(year: 2026, month: 12, day: 15))
    }

    @Test func aUrlPropertyIsAWebAddressAndNothingElseIsUnlessItIsWrittenAsOne() {
        func address(_ key: String, _ text: String) -> String? { NoteProperty(key: key, value: .text(text)).webAddress?.absoluteString }
        #expect(address("source_url", "https://example.com/a?b=1") == "https://example.com/a?b=1")
        #expect(address("source_url", "example.com/x") == "https://example.com/x")      // as a link's own address is: a scheme is put before it
        #expect(address("url", " http://example.com ") == "http://example.com")
        #expect(address("description", "see https://example.com") == nil)                 // text with an address in it is text
        #expect(address("description", "https://example.com") == "https://example.com")
        #expect(address("description", "example.com") == nil)
        #expect(address("source_url", "") == nil && address("source_url", "not a url") == nil && address("source_url", "mailto:a@b.c") == nil)
        #expect(NoteProperty(key: "source_url", value: .tags(["a"])).webAddress == nil)
    }

    @Test func namesAreInSentenceCase() {
        func name(_ key: String) -> String { NoteProperty(key: key, value: .text("")).name }
        #expect(name("created") == "Created")
        #expect(name("source_url") == "URL")
        #expect(name("granola_id") == "Granola ID")
        #expect(name("date-created") == "Date created")
        #expect(name("Date Created") == "Date created")
        #expect(name("iPhone model") == "IPhone model")
    }

    @Test func valuesOfEveryShape() throws {
        let properties = try #require(parse("""
        a: plain words
        b: 'it''s'
        c: [one, "two, three", 'four']
        d:
          - x
          - y
        e: >-
          folded
          over lines
        f: |
          kept
          as lines
        tags: ai, #ml product
        when: 2026-12-15T09:30
        empty:
        # a comment

        g: wraps onto
          the next line
        """))
        let values = Dictionary(uniqueKeysWithValues: properties.map { ($0.key, $0.value) })
        #expect(values["a"] == .text("plain words"))
        #expect(values["b"] == .text("it's"))
        #expect(values["c"] == .list(["one", "two, three", "four"]))
        #expect(values["d"] == .list(["x", "y"]))
        #expect(values["e"] == .text("folded over lines"))
        #expect(values["f"] == .text("kept\nas lines"))
        #expect(values["tags"] == .tags(["ai", "ml", "product"]))
        #expect(values["empty"] == .text(""))
        #expect(values["g"] == .text("wraps onto the next line"))
        guard case .date(_, let hasTime)? = values["when"] else { Issue.record("not a date"); return }
        #expect(hasTime)
    }

    @Test func whatIsNotReadIsNotProperties() {
        #expect(parse("a:\n  b: nested") == nil)
        #expect(parse("just words") == nil)
        #expect(parse("a: {b: c}") == nil)
        #expect(parse("a: &anchor x") == nil)
        #expect(parse("a: [unclosed") == nil)
        #expect(parse("a: 2026-13-45")?.first?.value == .text("2026-13-45"))   // not a date, so words
    }
}

@Suite struct PropertyEditingTests {
    private let yaml = "type: \"video\"\n# note\ntags:\n - \"ai\"\n - \"ml\"\ncreated: 2026-12-15\nurl: https://x.test"

    @Test func eachPropertyKnowsWhereItIsWritten() throws {
        let properties = try #require(NoteProperties.parse(yaml))
        let ns = yaml as NSString
        #expect(properties.map { ns.substring(with: $0.range) } == ["type: \"video\"", "tags:\n - \"ai\"\n - \"ml\"", "created: 2026-12-15", "url: https://x.test"])
    }

    @Test func aChangedPropertyIsWrittenBackInPlace() throws {
        let properties = try #require(NoteProperties.parse(yaml))
        let tags = properties[1]
        let edited = NoteProperty(key: tags.key, value: tags.value.replacingText("#ai, ml  new #tag"))
        #expect(edited.value == .tags(["ai", "ml", "new", "tag"]))
        let text = (yaml as NSString).replacingCharacters(in: tags.range, with: edited.yaml)
        let again = try #require(NoteProperties.parse(text))
        #expect(again.map(\.key) == properties.map(\.key))
        #expect(again[1].value == .tags(["ai", "ml", "new", "tag"]))
        #expect(again[0] == NoteProperty(key: "type", value: .text("video"), range: again[0].range) && again[3].value == properties[3].value)
    }

    @Test func everyKindOfValueSurvivesBeingWritten() throws {
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9, minute: 30)))
        let values: [NoteProperty.Value] = [.text("say \"hi\" \\ there\nnext line\ttab"), .text(""), .text("2026-12-15x"), .list(["a, b", "c"]), .list([]), .tags(["x"]), .tags([]),
                                           .date(date, hasTime: true), .date(Calendar.current.startOfDay(for: date), hasTime: false)]
        for value in values {
            var key = "k"
            if case .tags = value { key = "tags" }   // tags are what `tags:` holds
            let written = NoteProperty(key: key, value: value).yaml
            let read = try #require(NoteProperties.parse(written), "\(written)")
            #expect(read.count == 1 && read[0].value == value, "\(value) as \(written)")
            #expect(read[0].range == NSRange(location: 0, length: (written as NSString).length))
        }
    }

    @Test func typedTextBecomesTheValuesKind() {
        #expect(NoteProperty.Value.text("x").replacingText("  hello \n").editableText == "hello")
        #expect(NoteProperty.Value.list([]).replacingText("a, , b").editableText == "a, b")
        #expect(NoteProperty.Value.tags([]).editableText == "")
        #expect(NoteProperty.Value.tags(["a", "b"]).editableText == "#a #b")
        let date = Date()
        #expect(NoteProperty.Value.date(date, hasTime: false).editableText == nil)
        #expect(NoteProperty.Value.date(date, hasTime: false).replacingText("anything") == .date(date, hasTime: false))
    }

    @Test func rangesAreInTheNoteOnceTheBlockIsRead() throws {
        let note = "---\ntype: video\ntags:\n - ai\n---\nBody"
        let block = try #require(LivePreviewModel.parse(note).properties)
        #expect(block.properties.map { (note as NSString).substring(with: $0.range) } == ["type: video", "tags:\n - ai"])
    }
}

@Suite struct PropertiesBlockTests {
    private let note = "---\ntype: video\ntags:\n - ai\n---\nBody line\n\nMore\n"

    @Test func frontmatterThatCanBeShownIsPropertiesAtTheTop() throws {
        let model = LivePreviewModel.parse(note)
        let block = try #require(model.properties)
        #expect(block.lines == 0...4)
        #expect(block.range == NSRange(location: 0, length: 31))
        #expect(block.properties.map(\.name) == ["Type", "Tags"])
    }

    @Test func frontmatterThatCannotBeShownStaysAsWritten() {
        #expect(LivePreviewModel.parse("---\na:\n  b: c\n---\nBody").properties == nil)
        #expect(LivePreviewModel.parse("---\n---\nBody").properties == nil)
        #expect(LivePreviewModel.parse("---\ntype: x\nnever closed\n").properties == nil)
        #expect(LivePreviewModel.parse("Body\n---\ntype: x\n---\n").properties == nil)   // frontmatter starts the note
        #expect(LivePreviewModel.parse(cell: "---\ntype: x\n---").properties == nil)
    }

    @Test func theCaretNeverRestsInThem() {
        let model = LivePreviewModel.parse(note)
        let bodyStart = 32
        #expect(model.restingCaret(0, from: 40) == bodyStart)
        #expect(model.restingCaret(20, from: 0) == bodyStart)
        #expect(model.restingCaret(31, from: 32) == bodyStart)   // Left from the start of the text stays there: the editor goes to the title
        #expect(model.textStart == bodyStart && LivePreviewModel.parse("## Heading").textStart == 0)
        #expect(model.isInProperties(10) && !model.isInProperties(bodyStart))
        // a note that is only properties: the end of them
        let only = LivePreviewModel.parse("---\na: b\n---")
        #expect(only.restingCaret(0, from: 3) == 12)
        // under them, the caret rests as it would on the line it goes to: after a heading's or a list item's hidden marker, never in it
        let heading = LivePreviewModel.parse("---\na: b\n---\n## Plan\nx")
        #expect(heading.textStart == 13 && heading.restingCaret(5, from: 0) == 16 && heading.firstCaret == 16)
        #expect(LivePreviewModel.parse("---\na: b\n---\n- item").restingCaret(5, from: 0) == 15)
    }

    @Test func backspaceAtAHeadingUnderThemGoesToTheTitleAndKeepsIt() {
        let text = "---\na: b\n---\n## Plan\nx"
        let model = LivePreviewModel.parse(text)
        #expect(model.isAtTextStart(16))                      // after the heading's marker, where the caret rests
        #expect(!model.isAtTextStart(17))
        #expect(Formatting.removingEmptyLineBelowTitle(in: text, textStart: model.textStart) == nil)   // nothing is taken away on the way
    }

    @Test func theyCannotBeChanged() {
        let model = LivePreviewModel.parse(note)
        #expect(model.blocksEdit(in: NSRange(location: 5, length: 0), replacement: "x"))        // typed in them
        #expect(model.blocksEdit(in: NSRange(location: 0, length: 0), replacement: "x"))        // before them
        #expect(model.blocksEdit(in: NSRange(location: 10, length: 5), replacement: ""))        // deleted in part
        #expect(model.blocksEdit(in: NSRange(location: 31, length: 1), replacement: ""))        // the line break after them
        #expect(model.blocksEdit(in: NSRange(location: 0, length: 50), replacement: "x"))       // everything replaced
        #expect(!model.blocksEdit(in: NSRange(location: 32, length: 0), replacement: "x"))      // the text under them
        #expect(!model.blocksEdit(in: NSRange(location: 32, length: 4), replacement: ""))
        let only = LivePreviewModel.parse("---\na: b\n---")
        #expect(only.blocksEdit(in: NSRange(location: 12, length: 0), replacement: "x"))
        #expect(!only.blocksEdit(in: NSRange(location: 12, length: 0), replacement: "\n"))      // a line to write on
        #expect(!LivePreviewModel.parse("Body").blocksEdit(in: NSRange(location: 0, length: 0), replacement: "x"))
    }

    @Test func somethingPutInThemGoesUnderThem() {
        #expect(LivePreviewModel.parse(note).placeOutsideObject(12) == 32)
        #expect(LivePreviewModel.parse(note).placeOutsideObject(40) == 40)
    }
}


@Suite struct PropertiesAddingAndRemovingTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func removalTakesTheFrontmatterAndTheBreaksAfterIt() throws {
        let text = "---\ndescription: A\ntags:\n  - x\n---\n\nBody\n"
        let edit = try #require(NoteProperties.removal(from: text))
        #expect(edit.applied(to: text) == "Body\n")
        #expect(edit.selection == NSRange(location: 0, length: 0))
    }

    @Test func removalNeedsPropertiesThatAreShown() {
        #expect(NoteProperties.removal(from: "Body\n") == nil)
        #expect(NoteProperties.removal(from: "---\n---\nBody") == nil)
        #expect(NoteProperties.removal(from: "---\nnested:\n  a: 1\n---\nBody") == nil)   // shown as written: not the properties' to take
    }

    @Test func additionPutsTheDefaultsAtTheTop() throws {
        let text = "Body\n"
        let edit = try #require(NoteProperties.addition(to: text, on: date))
        let result = edit.applied(to: text)
        #expect(result.hasSuffix("---\nBody\n"))
        let block = try #require(NoteProperties.block(in: result))
        #expect(NoteProperties.removal(from: result)?.applied(to: result) == text)
        #expect(block.location == 0)
        #expect(edit.selection.location == (result as NSString).range(of: "Body").location)
    }

    @Test func additionIsNotMadeToANoteThatHasFrontmatter() {
        #expect(NoteProperties.addition(to: "---\na: b\n---\nBody", on: date) == nil)
        #expect(NoteProperties.addition(to: "---\nnested:\n  a: 1\n---\nBody", on: date) == nil)
    }

    @Test func addedPropertiesAreRead() throws {
        let result = try #require(NoteProperties.addition(to: "", on: date)).applied(to: "")
        let block = try #require(NoteProperties.block(in: result))
        let model = LivePreviewModel.parse(result)
        #expect(model.properties?.range == block)
        #expect(model.properties?.properties.map(\.key) == ["description", "created", "tags"])
        #expect(model.properties?.properties.last?.value == .tags([]))
    }
}

@Suite struct PropertyCatalogTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let text = "---\ndescription: \"A\"\nsource_url: \"https://example.com\"\ngranola_id: abc\ntags:\n - \"x\"\n---\nBody\n"

    @Test func theCatalogIsInTheOrderTheyAreShownAndHasThreeDefaults() {
        #expect(PropertyCatalog.all.map(\.key) == ["description", "type", "source_url", "created", "tags"])
        #expect(PropertyCatalog.defaults.map(\.key) == ["description", "created", "tags"])
        #expect(PropertyCatalog.all.map(\.input) == [.text, .text, .text, .date, .tags])
        #expect(PropertyCatalog.definition(for: "source_url")?.label == "URL")
    }

    @Test func aLabelIsTheCatalogsAndAnotherNameIsDerived() {
        #expect(NoteProperty(key: "source_url", value: .text("")).name == "URL")
        #expect(NoteProperty(key: "granola_id", value: .text("")).name == "Granola ID")
    }

    @Test func aPropertyIsRemovedWithItsLines() throws {
        let edit = try #require(NoteProperties.removal(ofProperty: 3, from: text))   // tags, which has an item on a line of its own
        #expect(edit.applied(to: text) == "---\ndescription: \"A\"\nsource_url: \"https://example.com\"\ngranola_id: abc\n---\nBody\n")
        let first = try #require(NoteProperties.removal(ofProperty: 0, from: text))
        #expect(first.applied(to: text).hasPrefix("---\nsource_url:"))
    }

    @Test func theLastOneLeftTakesTheBlockWithIt() throws {
        let one = "---\ndescription: \"A\"\n---\n\nBody\n"
        #expect(try #require(NoteProperties.removal(ofProperty: 0, from: one)).applied(to: one) == "Body\n")
        #expect(NoteProperties.removal(ofProperty: 5, from: text) == nil)
    }

    @Test func availableAreThoseTheNoteDoesNotHave() {
        #expect(NoteProperties.available(in: text).map(\.key) == ["type", "created"])
        #expect(NoteProperties.available(in: "Body").isEmpty)
    }

    @Test func aPropertyIsAddedInItsPlace() throws {
        func added(_ key: String, to text: String) throws -> [String] {
            let definition = try #require(PropertyCatalog.definition(for: key))
            let edit = try #require(NoteProperties.addition(of: definition, to: text, on: date))
            let result = edit.applied(to: text)
            let block = try #require(NoteProperties.block(in: result))
            let inside = (result as NSString).substring(with: block).split(separator: "\n", omittingEmptySubsequences: false).dropFirst().dropLast()
            return try #require(NoteProperties.parse(inside.joined(separator: "\n"))).map(\.key)
        }
        #expect(try added("type", to: text) == ["description", "type", "source_url", "granola_id", "tags"])       // before the first later one
        #expect(try added("created", to: text) == ["description", "source_url", "granola_id", "created", "tags"])
        #expect(try added("description", to: "---\ntags: []\n---\n") == ["description", "tags"])
        let withoutTags = "---\ndescription: \"A\"\n---\nBody"
        #expect(try added("tags", to: withoutTags) == ["description", "tags"])                                    // at the end
        #expect(NoteProperties.addition(of: PropertyCatalog.all[0], to: text, on: date) == nil)                   // it has it
        #expect(NoteProperties.addition(of: PropertyCatalog.all[0], to: "Body", on: date) == nil)                 // no properties to add to
    }

    @Test func anAddedDateIsToday() throws {
        let edit = try #require(NoteProperties.addition(of: PropertyCatalog.definition(for: "created")!, to: "---\ntags: []\n---\n", on: date))
        #expect(edit.replacement.hasPrefix("created: \""))
    }
}

@Suite struct PropertiesChangeTests {
    @Test func aNoteWithNoFrontmatterCanHaveItsPropertiesEnabled() {
        #expect(NoteProperties.change(for: "") == .add)
        #expect(NoteProperties.change(for: "Body\n---\nmore") == .add)
    }

    @Test func aNoteWithPropertiesCanHaveThemDisabled() {
        #expect(NoteProperties.change(for: "---\na: b\n---\nBody") == .remove)
    }

    @Test func whenTheModelKnowsWhetherThePropertiesAreShownTheTextIsNotReadAgain() {
        // the same answers as above, from what the editor's model already has
        #expect(NoteProperties.change(for: "", shown: false) == .add)
        #expect(NoteProperties.change(for: "---\na: b\n---\nBody", shown: true) == .remove)
        #expect(NoteProperties.change(for: "---\nnested:\n  a: 1\n---\nBody", shown: false) == nil)
        #expect(NoteProperties.change(for: "Body", shown: { Issue.record("read the text"); return false }()) == .add)
    }

    @Test func frontmatterShownAsWrittenOffersNothing() {
        #expect(NoteProperties.change(for: "---\nnested:\n  a: 1\n---\nBody") == nil)
        #expect(NoteProperties.change(for: "---\n---\nBody") == nil)
    }
}

/// Enabling and disabling the properties of a note that is not open, in its file.
@Suite struct PropertiesInFileTests {
    @Test func aNoteOnDiskHasItsPropertiesEnabledAndThenDisabled() throws {
        let workspace = ScratchWorkspace()
        let url = workspace.write("Note.md", "Body\n")
        try NoteProperties.apply(.add, toFileAt: url, on: Date())
        let enabled = workspace.read("Note.md") ?? ""
        #expect(enabled.hasPrefix("---\n") && enabled.hasSuffix("---\nBody\n") && NoteProperties.change(for: enabled) == .remove)
        try NoteProperties.apply(.remove, toFileAt: url, on: Date())
        #expect(workspace.read("Note.md") == "Body\n")
    }

    @Test func aChangeThatIsNotOfferedLeavesTheFileAsItIs() throws {
        let workspace = ScratchWorkspace()
        let url = workspace.write("Note.md", "---\nnested:\n  a: 1\n---\nBody\n")
        try NoteProperties.apply(.remove, toFileAt: url, on: Date())
        #expect(workspace.read("Note.md") == "---\nnested:\n  a: 1\n---\nBody\n")
    }

    @Test func aNoteThatCannotBeEditedIsLeftAlone() throws {
        let workspace = ScratchWorkspace()
        let url = workspace.write("Windows.md", "Body\r\n")
        #expect(throws: OperationError.self) { try NoteProperties.apply(.add, toFileAt: url, on: Date()) }
        #expect(workspace.read("Windows.md") == "Body\r\n")
    }
}
