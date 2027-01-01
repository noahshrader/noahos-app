import Testing
import Foundation
import CryptoKit
@testable import NoahOSCore

@Suite struct TagTests {
    @Test func frontmatterForms() {
        #expect(TagParser.tags(in: "---\ntags: [a, b]\n---\nbody") == ["a", "b"])
        #expect(TagParser.tags(in: "---\ntags:\n  - x\n  - \"#y\"\n---\n") == ["x", "y"])
        #expect(TagParser.tags(in: "---\ntags: one, two\n---\n") == ["one", "two"])
        #expect(TagParser.tags(in: "no front\ntags: nope\n") == [])
    }
    @Test func inlineTags() {
        #expect(TagParser.tags(in: "Hello #idea and #project/x here") == ["idea", "project/x"])
        #expect(TagParser.tags(in: "# Heading\n## Another\n") == [])
        #expect(TagParser.tags(in: "see http://x.com/#section and #123 and issue#7") == [])
        #expect(TagParser.tags(in: "```\n#incode\n```\nuse `#span` then #real") == ["real"])
        #expect(TagParser.tags(in: "---\ntitle: #notatag\n---\n") == [])  // inside frontmatter only tags: keys count
    }
}

@Suite struct EmbedTests {
    func index(_ paths: [String]) -> WorkspaceIndex {
        var i = WorkspaceIndex()
        for p in paths {
            i.attachmentPaths[PathKey.normalize(p)] = p
            i.attachmentsByName[PathKey.normalize((p as NSString).lastPathComponent), default: []].append(p)
        }
        return i
    }
    @Test func findsAndIgnores() {
        let t = "![[a b.png]] ![[Other Note]] ![[doc.pdf|300]] ![x](_attachments/c%20d.jpg) ![w](https://e.com/i.png) ![[a b.png]]"
        let refs = EmbedFinder.find(in: t).map(\.raw)
        #expect(refs == ["a b.png", "doc.pdf", "_attachments/c d.jpg"])
    }
    @Test func resolution() {
        let idx = index(["_attachments/a b.png", "_attachments/dup.jpg", "other/dup.jpg", "_attachments/Café.png".decomposedStringWithCanonicalMapping])
        func r(_ s: String, _ k: EmbedRef.Kind = .wiki, folder: String = "") -> EmbedResolution { EmbedResolver.resolve(EmbedRef(raw: s, kind: k), noteFolder: folder, index: idx) }
        #expect(r("a b.png") == .found("_attachments/a b.png"))
        #expect(r("_attachments/a b.png") == .found("_attachments/a b.png"))
        #expect(r("dup.jpg") == .ambiguous(["_attachments/dup.jpg", "other/dup.jpg"]))
        #expect(r("nope.png") == .missing)
        // typed composed (NFC), stored decomposed (NFD)
        if case .found = r("Café.png".precomposedStringWithCanonicalMapping) {} else { Issue.record("NFC/NFD mismatch") }
        #expect(r("../_attachments/a b.png", .markdown, folder: "x") == .found("_attachments/a b.png"))
    }
}

@Suite struct FolderTests {
    @Test func tree() {
        let t = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/B": 2, "A/B/C": 1, "Z": 1])
        #expect(t.map(\.name) == ["A", "Z"])
        #expect(t[0].count == 3 && t[0].children?.first?.name == "B" && t[1].children == nil)
    }

    @Test func aFolderKnowsItsOwnNotesApartFromItsSubfolders() {
        let t = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/B": 2], ownCounts: ["A": 1, "A/B": 2])
        #expect(t[0].count == 3 && t[0].ownCount == 1 && t[0].children?.first?.ownCount == 2)
    }

    @Test func theIndexCountsEachFolderOwnNotes() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("noahos-own-\(UUID().uuidString)")
        try fm.createDirectory(at: dir.appendingPathComponent("A/B"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        for path in ["A/one.md", "A/two.md", "A/B/three.md"] { try Data("x".utf8).write(to: dir.appendingPathComponent(path)) }
        let a = WorkspaceIndexer.build(root: dir).folders[0]
        #expect(a.count == 3 && a.ownCount == 2 && a.children?[0].ownCount == 1)
    }
}

/// Runs against the duplicate workspace. Skipped when it is not present.
@Suite struct WorkspaceIntegration {
    static let workspace = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOAHOS_TEST_WORKSPACE"] ?? NSHomeDirectory() + "/Documents/NoahOS-TestWorkspace")
    static var present: Bool { FileManager.default.fileExists(atPath: workspace.path) }

    static func fingerprint() -> [String: String] {
        var out: [String: String] = [:]
        let e = FileManager.default.enumerator(at: workspace, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [])!
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]), v.isRegularFile == true else { continue }
            let h = u.pathExtension == "md" ? SHA256.hash(data: (try? Data(contentsOf: u)) ?? Data()).description : "-"
            out[u.path] = "\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(h)"
        }
        return out
    }

    @Test(.enabled(if: WorkspaceIntegration.present)) func indexesEverythingAndChangesNothing() {
        let before = Self.fingerprint()
        let idx = WorkspaceIndexer.build(root: Self.workspace)
        var read = 0
        for n in idx.notes {
            let data = NoteWriter.read(Self.workspace.appendingPathComponent(n.id))?.data
            #expect(data != nil, "unreadable: \(n.id)")
            if let data { read += 1; _ = EmbedFinder.find(in: String(decoding: data, as: UTF8.self)) }
        }
        let after = Self.fingerprint()
        #expect(before == after, "workspace changed during indexing/reading")
        let mdOnDisk = before.keys.filter { $0.hasSuffix(".md") && !$0.contains("/.") }.count
        #expect(idx.notes.count == mdOnDisk)
        #expect(read == idx.notes.count)
        print("INDEX notes=\(idx.notes.count) folders(top)=\(idx.folders.count) tags=\(idx.tags.count) attachments=\(idx.attachmentPaths.count) skipped=\(idx.skippedContentCount) in \(String(format: "%.2f", idx.indexSeconds))s")
        print("TOP FOLDERS", idx.folders.map { "\($0.name)(\($0.count))" }.joined(separator: ", "))
        print("TOP TAGS", idx.tags.sorted { $0.count > $1.count }.prefix(8).map { "\($0.name)(\($0.count))" }.joined(separator: ", "))
    }

    @Test(.enabled(if: WorkspaceIntegration.present)) func embedsResolveAcrossWorkspace() {
        let idx = WorkspaceIndexer.build(root: Self.workspace)
        var total = 0, found = 0, ambiguous = 0, missing = 0
        var missingSamples: [String] = []
        for n in idx.notes {
            guard let data = NoteWriter.read(Self.workspace.appendingPathComponent(n.id))?.data else { continue }
            for ref in EmbedFinder.find(in: String(decoding: data, as: UTF8.self)) {
                total += 1
                switch EmbedResolver.resolve(ref, noteFolder: n.folder, index: idx) {
                case .found: found += 1
                case .ambiguous: ambiguous += 1
                case .missing: missing += 1; if missingSamples.count < 5 { missingSamples.append(ref.raw) }
                }
            }
        }
        print("EMBEDS total=\(total) found=\(found) ambiguous=\(ambiguous) missing=\(missing) samples=\(missingSamples)")
        #expect(total > 0)
    }
}

@Suite struct DateBucketTests {
    @Test func buckets() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
        func title(_ daysAgo: Int) -> String { var buckets = DateBuckets(now: now, calendar: cal); return buckets.title(for: cal.date(byAdding: .day, value: -daysAgo, to: now)!) }
        #expect(title(0) == "Today")
        #expect(title(1) == "Yesterday")
        #expect(title(3) == "Previous 7 Days")
        #expect(title(20) == "Previous 30 Days")
        #expect(title(60) == "October")           // earlier this year: month name
        #expect(title(400).contains("2025"))      // another year: month and year
    }
    @Test func naturalOrderingIsFinderStyle() {
        #expect(["Note 10", "Note 2", "note 1"].sorted(by: naturalOrder) == ["note 1", "Note 2", "Note 10"])
    }
}

@Suite struct BlockTests {
    func slice(_ t: String, _ r: NSRange?) -> String? { r.map { (t as NSString).substring(with: $0) } }

    @Test func frontmatter() {
        let t = "---\ntitle: x\n---\nbody\n"
        #expect(slice(t, MarkdownBlocks.scan(t).frontmatter) == "---\ntitle: x\n---")
        let crlf = "---\r\na: 1\r\n---\r\nbody"
        #expect(MarkdownBlocks.scan(crlf).frontmatter != nil)
        #expect(MarkdownBlocks.scan("---\na: 1\n----\nbody").frontmatter == nil)        // `----` does not close it
        #expect(MarkdownBlocks.scan("---\na: 1\n--- text\nbody").frontmatter == nil)    // neither does `--- text`
        #expect(MarkdownBlocks.scan("intro\n---\na: 1\n---\n").frontmatter == nil)       // only at the very start
        #expect(MarkdownBlocks.scan("---\nnever closed\n").frontmatter == nil)
        #expect(slice("---\n---\nx", MarkdownBlocks.scan("---\n---\nx").frontmatter) == "---\n---")  // empty frontmatter
    }

    @Test func fences() {
        let t = "a\n```swift\n# not a heading\n```\nb\n~~~\nopen until the end\n"
        let blocks = MarkdownBlocks.scan(t)
        #expect(blocks.codeFences.count == 2)
        #expect(slice(t, blocks.codeFences[0]) == "```swift\n# not a heading\n```")
        #expect(NSMaxRange(blocks.codeFences[1]) == (t as NSString).length)           // unclosed fence runs to the end
        #expect(!blocks.isProse((t as NSString).range(of: "# not").location))
        #expect(blocks.isProse((t as NSString).range(of: "b\n").location))
        // a longer fence is not closed by a shorter one, and inline backticks are not fences
        #expect(MarkdownBlocks.scan("````\n```\nstill code\n````\n").codeFences.count == 1)
        #expect(MarkdownBlocks.scan("use ```code``` inline\n").codeFences.isEmpty)
    }

    @Test func tagsIgnoreFencesAndFrontmatterComments() {
        #expect(TagParser.tags(in: "---\n# comment #nottag\ntags: [real]\n---\n~~~\n#incode\n~~~\n#prose") == ["prose", "real"])
    }
}

@Suite struct ReviewRegressionTests {
    @Test func linkTargetsAreNotTags() {
        #expect(TagParser.tags(in: "see [[Note#Heading]] and [text](#anchor) and #real") == ["real"])
    }
    @Test func tagsAreCaseInsensitive() {
        #expect(TagParser.tags(in: "#Todo and #todo and\n---\n").sorted() == ["todo"])
        #expect(TagParser.tags(in: "---\ntags: [Work]\n---\n#work") == ["work"])
    }
    @Test func noteEmbedsWithDotsAreNotAttachments() {
        let t = "![[Plan v1.2]] ![[Meeting 2024.05.12]] ![[pic.png]] ![[shot.HEIC]] ![[x.custom]]"
        #expect(EmbedFinder.find(in: t).map(\.raw) == ["pic.png", "shot.HEIC"])
        #expect(EmbedFinder.find(in: t, workspaceExtensions: ["custom"]).map(\.raw) == ["pic.png", "shot.HEIC", "x.custom"])
    }
    @Test func sameTargetDifferentSyntaxIsTwoEmbeds() {
        let refs = EmbedFinder.find(in: "![[a.png]] ![](a.png)")
        #expect(refs.map(\.kind) == [.wiki, .markdown] && refs.map(\.raw) == ["a.png", "a.png"])
    }
    @Test func futureDatesFallInToday() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
        let future = cal.date(from: DateComponents(year: 2027, month: 1, day: 3))!
        var buckets = DateBuckets(now: now, calendar: cal)
        #expect(buckets.title(for: future) == "Today")
    }
    @Test func scanReusesTagsForUnchangedNotesAndStopsWhenCancelled() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("noahos-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("#alpha".utf8).write(to: dir.appendingPathComponent("a.md"))
        let first = WorkspaceIndexer.build(root: dir)
        #expect(first.tags.map(\.name) == ["alpha"])
        // same size and modified date: tags come from `previous`, proven by planting a tag the file does not contain
        var planted = first
        let rec = first.notesByID["a.md"]!
        planted.notesByID["a.md"] = NoteRecord(id: rec.id, title: rec.title, folder: rec.folder, modified: rec.modified, created: rec.created,
                                               byteCount: rec.byteCount, tags: ["planted"], contentSkipped: false)
        #expect(WorkspaceIndexer.build(root: dir, previous: planted).notes.first?.tags == ["planted"])
        #expect(WorkspaceIndexer.build(root: dir, isCancelled: { true }).notes.isEmpty)
    }
}

@Suite struct SymlinkRootTests {
    @Test func relativePathsAreCorrectWhenTheRootIsReachedThroughASymlink() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("noahos-link-\(UUID().uuidString)")
        let real = base.appendingPathComponent("real/Folder"), link = base.appendingPathComponent("link")
        try fm.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        try Data("x".utf8).write(to: real.appendingPathComponent("n.md"))
        try fm.createSymbolicLink(at: link, withDestinationURL: base.appendingPathComponent("real"))
        let idx = WorkspaceIndexer.build(root: link)
        #expect(idx.notes.map(\.id) == ["Folder/n.md"])
        #expect(idx.folders.map(\.name) == ["Folder"])
    }
}

@Suite struct FormattingTests {
    func run(_ edit: TextEdit?, on text: String) -> String? { edit?.applied(to: text) }
    func sel(_ s: String, _ r: String) -> NSRange { (s as NSString).range(of: r) }

    @Test func inlineWrapUnwrapAndCaret() {
        let t = "make this bold now"
        let r = sel(t, "this")
        let wrapped = Formatting.toggle(.bold, in: t, selection: r)
        #expect(wrapped.applied(to: t) == "make **this** bold now")
        #expect((wrapped.applied(to: t) as NSString).substring(with: wrapped.selection) == "this")
        // unwrap: markers outside the selection, then markers inside it
        let w = wrapped.applied(to: t)
        #expect(Formatting.toggle(.bold, in: w, selection: wrapped.selection).applied(to: w) == t)
        #expect(Formatting.toggle(.bold, in: w, selection: sel(w, "**this**")).applied(to: w) == t)
        // empty selection: empty pair, caret between; again removes it
        let pair = Formatting.toggle(.code, in: "a b", selection: NSRange(location: 1, length: 0))
        #expect(pair.applied(to: "a b") == "a`` b" && pair.selection == NSRange(location: 2, length: 0))
        #expect(Formatting.toggle(.code, in: "a`` b", selection: NSRange(location: 2, length: 0)).applied(to: "a`` b") == "a b")
    }

    @Test func inlineStyleLeavesBlockMarkersAndLineBreaksOut() {
        func styled(_ inline: Formatting.Inline, _ text: String, _ selected: NSRange? = nil) -> String {
            Formatting.toggle(inline, in: text, selection: selected ?? NSRange(location: 0, length: (text as NSString).length)).applied(to: text)
        }
        // a quote and the heading after it, selected whole (the selection ends after the line break, as a triple click leaves it)
        let quote = "> I use my time.\n## Purpose\nTo create.\n"
        #expect(styled(.bold, quote, NSRange(location: 0, length: 17)) == "> **I use my time.**\n## Purpose\nTo create.\n")
        #expect(styled(.italic, quote) == "> *I use my time.*\n## *Purpose*\n*To create.*\n")
        // lists and tasks: each item's text, not its marker
        #expect(styled(.strike, "- a\n1. b\n- [ ] c") == "- ~~a~~\n1. ~~b~~\n- [ ] ~~c~~")
        // blank lines are left alone, and spaces at the ends of the selection are not styled
        #expect(styled(.bold, "one\n\ntwo") == "**one**\n\n**two**")
        #expect(styled(.bold, " one ") == " **one** ")
        // some lines styled already: the rest are styled, not those unstyled; all styled: it comes off all
        #expect(styled(.bold, "**a**\nb") == "**a**\n**b**")
        #expect(styled(.bold, "**a**\n**b**") == "a\nb")
        // the selection after it is the styled text, from the first line to the last
        let edit = Formatting.toggle(.bold, in: "- a\n- b", selection: NSRange(location: 0, length: 7))
        #expect((edit.applied(to: "- a\n- b") as NSString).substring(with: edit.selection) == "a**\n- **b")
        // only a marker selected: nothing to style
        #expect(styled(.bold, "> ", NSRange(location: 0, length: 2)) == "> ")
    }

    /// A line of which part is bold (a pasted "**Label:** text"): selected whole, the key makes all of it bold and, pressed again, none of it, whatever the first press found there.
    @Test func inlineStyleOverPartlyStyledText() {
        func toggled(_ inline: Formatting.Inline, _ text: String, _ selected: String? = nil) -> (text: String, selected: String) {
            let range = selected.map { (text as NSString).range(of: $0) } ?? NSRange(location: 0, length: (text as NSString).length)
            let edit = Formatting.toggle(inline, in: text, selection: range)
            let result = edit.applied(to: text)
            return (result, (result as NSString).substring(with: edit.selection))
        }
        let line = "- **Who's In Town NOW:** live map and list."
        let item = "**Who's In Town NOW:** live map and list."
        let on = toggled(.bold, line, item)
        #expect(on.text == "- **Who's In Town NOW: live map and list.**")      // one pair, none inside it
        #expect(on.selected == "Who's In Town NOW: live map and list.")
        #expect(toggled(.bold, on.text, on.selected).text == "- Who's In Town NOW: live map and list.")      // and the second press takes all of it off
        // the whole line selected, a triple click's selection, line break and all
        #expect(toggled(.bold, line + "\n").text == "- **Who's In Town NOW: live map and list.**\n")
        // a line as ChatGPT wrote it, from a real note
        let real = "- **Who's In Town NOW:** live map and alternative list, friends' pins, default five-mile discovery radius, color-coded friend circles."
        let boldAll = toggled(.bold, real, String(real.dropFirst(2)))
        #expect(boldAll.text == "- **Who's In Town NOW: live map and alternative list, friends' pins, default five-mile discovery radius, color-coded friend circles.**")
        #expect(toggled(.bold, boldAll.text, boldAll.selected).text == "- Who's In Town NOW: live map and alternative list, friends' pins, default five-mile discovery radius, color-coded friend circles.")
        // bold in the middle, at the end, and twice
        #expect(toggled(.bold, "a **b** c").text == "**a b c**")
        #expect(toggled(.bold, "a **b**").text == "**a b**")
        #expect(toggled(.bold, "**a** b **c**").text == "**a b c**")
        #expect(toggled(.bold, "**a b c**").text == "a b c")
        // a selection that reaches into a span takes the span whole
        #expect(toggled(.bold, "x **abc** y", "x **ab").text == "**x abc** y")
        // other styles are not touched, and the other style is not confused with it
        #expect(toggled(.bold, "*a* **b** c").text == "***a* b c**")
        #expect(toggled(.italic, "**a** *b* c").text == "***a** b c*")
        #expect(toggled(.bold, "***a*** b").text == "***a* b**")      // bold and italic: the bold is put on b too, and the italic stays on a
        // a line with it all styled and a line with none: the other line is styled, not the first one's style taken off
        #expect(toggled(.bold, "**a** b\n**c**").text == "**a b**\n**c**")
    }

    /// Pasted text has markers that pair with nothing (`Who's In Town** is …`): they are not left to pair with the ones the key writes, which broke the line (`**Town** is … leave.**`), and each
    /// further press more. Bold put on is one pair and bold taken off leaves none, however the line began, and a line the key left like that is put right by it.
    @Test func strayMarkersAreTakenOutWithTheStyle() {
        func toggled(_ text: String, _ selected: NSRange? = nil) -> (text: String, selection: NSRange) {
            let edit = Formatting.toggle(.bold, in: text, selection: selected ?? NSRange(location: 0, length: (text as NSString).length))
            return (edit.applied(to: text), edit.selection)
        }
        func markers(_ text: String) -> Int { text.components(separatedBy: "**").count - 1 }
        let pasted = "Who's In Town** is a privacy-conscious social utility, tagline **\"Find Your People.\"** It helps users discover when friends are nearby. The framing was the **\"Proximity Paradox\"**: frequent travelers share cities until after they leave."
        let on = toggled(pasted)
        #expect(on.text == "**Who's In Town is a privacy-conscious social utility, tagline \"Find Your People.\" It helps users discover when friends are nearby. The framing was the \"Proximity Paradox\": frequent travelers share cities until after they leave.**")
        let off = toggled(on.text, on.selection)
        #expect(markers(off.text) == 0 && !off.text.contains("*"))
        #expect(toggled(off.text).text == on.text)      // and on again, as before
        // a line the key had left as the first presses did
        for broken in ["**Who's In Town is a thing that ends.****", "**Who's In Town** is a thing that ends.**", "Who's In Town is a thing that ends.**"] {
            #expect(toggled(broken).text == "**Who's In Town is a thing that ends.**" || toggled(broken).text == "Who's In Town is a thing that ends.", "\(broken)")
        }
        #expect(toggled("**Who's In Town is a thing that ends.****").text == "**Who's In Town is a thing that ends.**")
        // a marker at the start or the end, with text on one side only
        #expect(toggled("**word and more").text == "**word and more**")
        #expect(toggled("word and more**").text == "**word and more**")
        // markers that are text: spaced round, in code (and a line of nothing else is an empty pair, which comes off)
        #expect(toggled("a ** b").text == "**a ** b**")
        #expect(toggled("use `a**b` here").text == "**use `a**b` here**")
        #expect(toggled("****").text == "")
        // only the selection is cleaned, not the rest of the line
        let partial = "one** two** three"
        #expect(toggled(partial, (partial as NSString).range(of: "one** two")).text == "**one two**** three")
    }

    @Test func italicIsNotConfusedWithBold() {
        let bold = "x **word** y"
        let edit = Formatting.toggle(.italic, in: bold, selection: sel(bold, "word"))
        #expect(edit.applied(to: bold) == "x ***word*** y")   // adds italic on top of bold, does not strip half the bold
    }

    @Test func emojiAndUnicodeSelections() {
        let t = "a 🎉 b é"
        let edit = Formatting.toggle(.italic, in: t, selection: sel(t, "🎉"))
        #expect(edit.applied(to: t) == "a *🎉* b é")
    }

    @Test func bulletsToggleAndKeepIndentAndBlankLines() {
        let t = "one\n  two\n\nthree"
        let all = NSRange(location: 0, length: (t as NSString).length)
        let on = run(Formatting.toggle(.bullet, in: t, selection: all), on: t)
        #expect(on == "- one\n  - two\n\n- three")
        #expect(run(Formatting.toggle(.bullet, in: on!, selection: NSRange(location: 0, length: (on! as NSString).length)), on: on!) == t)
    }

    @Test func numberedAndTasks() {
        let t = "a\nb"
        let all = NSRange(location: 0, length: 3)
        #expect(run(Formatting.toggle(.numbered, in: t, selection: all), on: t) == "1. a\n2. b")
        let tasks = run(Formatting.toggle(.task, in: "- a\n- b", selection: NSRange(location: 0, length: 7)), on: "- a\n- b")
        #expect(tasks == "- [ ] a\n- [ ] b")
        #expect(run(Formatting.toggleChecked(in: "- [ ] a\n- [x] b", selection: NSRange(location: 0, length: 15)), on: "- [ ] a\n- [x] b") == "- [x] a\n- [ ] b")
        #expect(Formatting.toggleChecked(in: "plain", selection: NSRange(location: 0, length: 0)) == nil)
    }

    @Test func headingsReplaceOrRemove() {
        let c = NSRange(location: 2, length: 0)
        #expect(run(Formatting.toggle(.heading(2), in: "title", selection: c), on: "title") == "## title")
        #expect(run(Formatting.toggle(.heading(1), in: "## title", selection: c), on: "## title") == "# title")
        #expect(run(Formatting.toggle(.heading(2), in: "## title", selection: c), on: "## title") == "title")
    }

    @Test func aFolderIsOfferedEveryPlaceItCanGo() {
        let tree = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/x": 2, "A/x/deep": 1, "A/y": 1, "B": 1, "C": 4])
        func shape(_ places: [MoveDestination]) -> [String] { places.flatMap { [$0.path + ($0.isAllowed ? "" : "*")] + shape($0.children).map { "  " + $0 } } }
        // a folder in a folder: the top level, its sibling, the other folders and everything in them; not itself, what is in it, or where it is
        let x = tree.destinations(forMoving: "A/x", inbox: InboxSettings())
        #expect(x.topLevel)
        #expect(shape(x.folders) == ["A*", "  A/y", "B", "C"])             // A holds a place for it but it is already there: shown for what is in it
        // a folder at the top level: it cannot go to the top, and not into itself or what is in it
        let a = tree.destinations(forMoving: "A", inbox: InboxSettings())
        #expect(!a.topLevel && shape(a.folders) == ["B", "C"])
        // a folder with nowhere else to go
        let only = WorkspaceIndexer.folderTree(counts: ["A": 1]).destinations(forMoving: "A", inbox: InboxSettings())
        #expect(!only.topLevel && only.folders.isEmpty)
        #expect(x.folders[1] == MoveDestination(path: "B", name: "B", isAllowed: true, children: []))
        // a note: every folder but its own (shown for what is in it), and not the top level
        let inX = tree.destinations(forMovingNoteIn: "A/x", inbox: InboxSettings())
        #expect(!inX.topLevel && shape(inX.folders) == ["A", "  A/x*", "    A/x/deep", "  A/y", "B", "C"])      // never the top level: notes are kept in folders
        let top = tree.destinations(forMovingNoteIn: "", inbox: InboxSettings())
        #expect(!top.topLevel && shape(top.folders) == ["A", "  A/x", "    A/x/deep", "  A/y", "B", "C"])
    }

    @Test func theTreeShowsAMoveBeforeTheDiskHasIt() {
        let tree = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/x": 2, "A/x/deep": 1, "A/y": 1, "B": 1, "C": 4])
        let inB = tree.moving("A/x", into: "B")
        #expect(inB.map(\.id) == ["A", "B", "C"])
        #expect(inB[0].count == 1 && inB[0].children?.map(\.id) == ["A/y"])                       // A lost the two notes of x
        #expect(inB[1].count == 3 && inB[1].children?.map(\.id) == ["B/x"] && inB[1].children?[0].children?.map(\.id) == ["B/x/deep"])
        let top = tree.moving("A/y", into: "")
        #expect(top.map(\.id) == ["A", "B", "C", "y"] && top[0].count == 2)
        let emptied = tree.moving("A/x", into: "C").moving("A/y", into: "C")
        #expect(emptied.map(\.id) == ["B", "C"])                                                      // a folder left with no notes is gone, as in the index
        #expect(tree.moving("A", into: "A/x") == tree)                                              // into itself: no change
        #expect(tree.moving("nope", into: "B") == tree && tree.moving("B", into: "") == tree)
        #expect(tree.moving("C", into: "B")[1].children?.map(\.id) == ["B/C"] && tree.moving("C", into: "B").count == 2)
    }

    @Test func theTreeShowsARenameBeforeTheDiskHasItInTheFoldersPlace() {
        let tree = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/x": 2, "A/x/deep": 1, "A/y": 1, "B": 1, "C": 4])
        let named = tree.naming("A/x", "Zed")
        #expect(named[0].children?.map(\.name) == ["Zed", "y"] && named[0].children?.map(\.id) == ["A/x", "A/y"])   // its path, so its place, until the disk has it
        #expect(named[0].children?[0].children?.map(\.id) == ["A/x/deep"] && named[0].children?[0].count == 2)
        #expect(tree.naming("C", "Alpha").map(\.name) == ["A", "B", "Alpha"] && tree.naming("nope", "Z") == tree)
        var state = WorkspaceState()
        state.folderOrder[""] = ["C", "A", "B"]
        #expect(state.ordered(tree.naming("C", "Zulu")).map(\.name) == ["Zulu", "A", "B"])           // ranked by its path, not the name it shows
    }

    @Test func foldersAreSortedByNameEitherWayAndCanBeDraggedFromThere() {
        let tree = WorkspaceIndexer.folderTree(counts: ["A": 4, "A/b": 1, "A/B2": 1, "A/a10": 1, "A/a9": 1])
        var state = WorkspaceState()
        state.sortFolders(in: "A", names: ["b", "B2", "a10", "a9"], ascending: true)
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["a9", "a10", "b", "B2"])      // numbers as numbers
        state.sortFolders(in: "A", names: ["a9", "a10", "b", "B2"], ascending: false)
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["B2", "b", "a10", "a9"])
        state.moveFolders(in: "A", names: ["B2", "b", "a10", "a9"], from: IndexSet(integer: 3), to: 0)
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["a9", "B2", "b", "a10"])
    }

    @Test func aFolderLevelSortedByNameStaysSortedAsFoldersComeAndADraggedOneDoesNot() {
        var state = WorkspaceState()
        state.sortFolders(in: "Planner", names: ["2024", "2025", "2026"], ascending: false)
        let tree = WorkspaceIndexer.folderTree(counts: ["Planner": 4, "Planner/2024": 1, "Planner/2025": 1, "Planner/2026": 1, "Planner/2027": 1])
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["2027", "2026", "2025", "2024"])      // the new year where Z to A puts it
        state.sortFolders(in: "Planner", names: ["2024", "2025", "2026"], ascending: true)
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["2024", "2025", "2026", "2027"])
        state.moveFolders(in: "Planner", names: ["2024", "2025", "2026"], from: IndexSet(integer: 2), to: 0)      // the person's own order: 2026, 2024, 2025
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["2026", "2024", "2025", "2027"])      // a new folder comes last
        state.folderOrder["Planner"] = ["2026", "2025"]
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["2026", "2025", "2024", "2027"])      // two folders dragged are not a sort
    }

    @Test func folderOrderFollowsTheDragAndUnlistedFoldersComeLast() {
        let tree = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/x": 1, "A/y": 1, "B": 1, "C": 1])
        var state = WorkspaceState()
        #expect(state.ordered(tree).map(\.name) == ["A", "B", "C"])
        state.moveFolders(in: "", names: ["A", "B", "C"], from: IndexSet(integer: 2), to: 0)         // C to the top
        #expect(state.ordered(tree).map(\.name) == ["C", "A", "B"])
        state.moveFolders(in: "", names: ["C", "A", "B"], from: IndexSet(integer: 0), to: 3)         // C to the end
        #expect(state.ordered(tree).map(\.name) == ["A", "B", "C"])
        state.moveFolders(in: "A", names: ["x", "y"], from: IndexSet(integer: 0), to: 2)
        #expect(state.ordered(tree)[0].children?.map(\.name) == ["y", "x"])
        // a folder created later is not in the saved order: it follows the listed ones (an order that is also A to Z is taken for the sort, `aFolderLevelSortedByName…`)
        let grown = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/x": 1, "A/y": 1, "B": 1, "C": 1, "0new": 1])
        var own = state
        own.moveFolders(in: "", names: ["A", "B", "C"], from: IndexSet(integer: 2), to: 0)
        #expect(own.ordered(grown).map(\.name) == ["C", "A", "B", "0new"])
        // saved order survives the state file, and an old file without it still loads
        let data = try! JSONEncoder().encode(state)
        #expect(try! JSONDecoder().decode(WorkspaceState.self, from: data).folderOrder == state.folderOrder)
        #expect(try! JSONDecoder().decode(WorkspaceState.self, from: Data("{\"pins\":[]}".utf8)).folderOrder.isEmpty)
    }

    @Test func inlineStylesComeOffSpansWhoseMarkersAreHidden() {
        func toggled(_ i: Formatting.Inline, _ text: String, _ at: NSRange) -> String { Formatting.toggle(i, in: text, selection: at).applied(to: text) }
        let t = "a **bold** b"
        #expect(toggled(.bold, t, NSRange(location: 6, length: 0)) == "a bold b")                 // caret in the word
        #expect(toggled(.bold, t, NSRange(location: 5, length: 2)) == "a bold b")                 // a selection in it
        #expect(Formatting.toggle(.bold, in: t, selection: NSRange(location: 6, length: 0)).selection == NSRange(location: 4, length: 0))
        #expect(toggled(.italic, "x ***both*** y", NSRange(location: 7, length: 0)) == "x **both** y")      // keeps the other style
        #expect(toggled(.bold, "x ***both*** y", NSRange(location: 7, length: 0)) == "x *both* y")
        #expect(toggled(.code, "a `code` b", NSRange(location: 4, length: 0)) == "a code b")
        #expect(toggled(.strike, "a ~~gone~~ b", NSRange(location: 5, length: 2)) == "a gone b")
        #expect(toggled(.bold, t, NSRange(location: 0, length: 0)) == "****a **bold** b")          // outside any span: starts one
    }

    @Test func prefixesStartOnAnEmptyLineAndComeOff() {
        let caret = NSRange(location: 0, length: 0)
        let box = Formatting.toggle(.task, in: "", selection: caret)
        #expect(box?.applied(to: "") == "- [ ] ")
        #expect(box?.selection == NSRange(location: 6, length: 0))
        // the marker alone is a checklist item: toggling again takes it off
        #expect(run(Formatting.toggle(.task, in: "- [ ] ", selection: NSRange(location: 6, length: 0)), on: "- [ ] ") == "")
        #expect(run(Formatting.toggle(.bullet, in: "a\n\nb", selection: NSRange(location: 2, length: 0)), on: "a\n\nb") == "a\n- \nb")
        #expect(run(Formatting.toggle(.heading(2), in: "", selection: caret), on: "") == "## ")
        // blank lines inside a multi-line selection are still skipped
        #expect(run(Formatting.toggle(.bullet, in: "a\n\nb", selection: NSRange(location: 0, length: 4)), on: "a\n\nb") == "- a\n\n- b")
    }

    @Test func editsAreMinimalAndCaretFollows() {
        let t = "keep this line\nchange me\nkeep that line\n"
        let edit = Formatting.toggle(.bullet, in: t, selection: NSRange(location: sel(t, "change").location + 2, length: 0))!
        #expect(edit.range == NSRange(location: sel(t, "change me").location, length: 0) && edit.replacement == "- ")
        #expect(edit.applied(to: t) == "keep this line\n- change me\nkeep that line\n")
        #expect(edit.selection.location == sel(t, "change").location + 2 + 2)
    }

    @Test func theCaretJustAfterAMarkerIsWhereTheFirstWordOfAnItemGoes() {
        func after(_ t: String, caret: Int) -> Bool { Formatting.isAfterMarker(in: t, caret: caret) }
        #expect(after("- ", caret: 2) && after("- [ ] ", caret: 6) && after("3. ", caret: 3) && after("> ", caret: 2) && after("## ", caret: 3))
        #expect(after("Note\n- ", caret: 7) && after("  - ", caret: 4))          // on a later line, and in a nested item
        #expect(!after("- x", caret: 3) && !after("- ", caret: 1))                 // text typed, or the caret inside the marker
        #expect(!after("", caret: 0) && !after("Note\n", caret: 5) && !after("Note", caret: 4))   // a plain line is the keyboard's own
    }

    @Test func returnKeyContinuesAndEndsLists() {
        func after(_ t: String, caret: Int) -> String? { Formatting.returnKey(in: t, caret: caret)?.applied(to: t) }
        func atEnd(_ t: String) -> String? { after(t, caret: t.utf16.count) }
        #expect(after("- item", caret: 6) == "- item\n- ")
        #expect(after("  - item", caret: 8) == "  - item\n  - ")
        #expect(after("- [x] done", caret: 10) == "- [x] done\n- [ ] ")
        #expect(after("3. third", caret: 8) == "3. third\n4. ")
        #expect(after("- split here", caret: 7) == "- split\n-  here")     // mid-line split keeps the rest on the new item
        #expect(after("- ", caret: 2) == "")                              // empty item ends the list
        #expect(atEnd("- a\n\t- b\n\t- ") == "- a\n\t- b\n- ")          // an empty nested item goes back to its parent's level
        #expect(atEnd("- a\n\t- b\n- ") == "- a\n\t- b\n")            // …and again ends the list
        #expect(atEnd("- a\n\t- b\n\t\t- c\n\t\t- ") == "- a\n\t- b\n\t\t- c\n\t- ")   // one level at a time
        #expect(atEnd("1. a\n\t1. b\n\t2. ") == "1. a\n\t1. b\n2. ")      // the parent's next number
        #expect(atEnd("1. a\n2. b\n\t1. c\n\t2. ") == "1. a\n2. b\n\t1. c\n3. ")   // the nearest parent, not the first
        #expect(atEnd("* a\n    - [x] b\n    - [ ] ") == "* a\n    - [x] b\n* ")   // spaces, and the parent's own bullet
        #expect(atEnd("\t- b\n\t- ") == "\t- b\n- ")                          // no parent above: the item's own marker
        #expect(after("plain text", caret: 10) == nil)
        #expect(after("# heading", caret: 9) == nil)
        #expect(after("- item", caret: 1) == nil)                        // caret inside the marker
    }
}

@Suite struct ContentAndWriterTests {
    func tmp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("noahos-w-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    func hash(_ s: String) -> String { DiskState.hash(Data(s.utf8)) }

    @Test func theHashIsTheLowercaseHexSHA256() {
        #expect(hash("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(hash("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hash("héllo\n").count == 64)
    }

    @Test func contentDecode() {
        #expect(NoteContent.decode(Data("héllo\n".utf8)) == .editable("héllo\n"))
        #expect(NoteContent.decode(Data()) == .editable(""))
        #expect(NoteContent.decode(Data([0xEF, 0xBB, 0xBF, 0x61])) == .editable("\u{FEFF}a"))     // BOM kept
        if case .readOnly(_, .invalidUTF8) = NoteContent.decode(Data([0xFF, 0xFE, 0x00])) {} else { Issue.record("expected invalid UTF-8") }
        if case .readOnly(_, .carriageReturns) = NoteContent.decode(Data("a\r\nb".utf8)) {} else { Issue.record("expected CR") }
        if case .readOnly(_, .nulBytes) = NoteContent.decode(Data("a\0b".utf8)) {} else { Issue.record("expected NUL") }
    }

    @Test func savesWhenDiskMatchesAndRefusesOtherwise() throws {
        let dir = try tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("n.md")
        try Data("one\n".utf8).write(to: url)
        let base = hash("one\n")
        // identical bytes: nothing written (mtime untouched)
        let before = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if case .unchanged = try NoteWriter.save(Data("one\n".utf8), to: url, expecting: base) {} else { Issue.record("expected unchanged") }
        #expect(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == before)
        // normal save
        if case .saved(let s) = try NoteWriter.save(Data("two\n".utf8), to: url, expecting: base) { #expect(s.sha256 == hash("two\n")) } else { Issue.record("expected saved") }
        #expect(try String(contentsOf: url, encoding: .utf8) == "two\n")
        // external edit after load: refused, external content kept, no temp litter
        try Data("theirs\n".utf8).write(to: url)
        #expect(throws: SaveError.conflict(onDisk: Data("theirs\n".utf8))) { try NoteWriter.save(Data("mine\n".utf8), to: url, expecting: hash("two\n")) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "theirs\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["n.md"])
        // a deleted note is never silently recreated
        try FileManager.default.removeItem(at: url)
        #expect(throws: SaveError.missing) { try NoteWriter.save(Data("x".utf8), to: url, expecting: hash("theirs\n")) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func saveKeepsPermissionsAndExtendedAttributes() throws {
        let dir = try tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("n.md")
        try Data("a".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        setxattr(url.path, "com.example.keep", "v", 1, 0, 0)
        _ = try NoteWriter.save(Data("b".utf8), to: url, expecting: hash("a"))
        #expect((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o640)
        #expect(getxattr(url.path, "com.example.keep", nil, 0, 0, 0) > 0)
    }

    @Test func copyNeverOverwrites() throws {
        let dir = try tmp(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Note.md")
        try Data("orig".utf8).write(to: url)
        let c1 = try NoteWriter.saveCopy(Data("1".utf8), besideNoteAt: url)
        let c2 = try NoteWriter.saveCopy(Data("2".utf8), besideNoteAt: url)
        #expect(c1.lastPathComponent == "Note (my edits).md" && c2.lastPathComponent == "Note (my edits 2).md")
        #expect(try String(contentsOf: url, encoding: .utf8) == "orig")
    }
}

@Suite struct EditingIntegration {
    @Test(.enabled(if: WorkspaceIntegration.present)) func everyNoteIsEditableAndEditsChangeOnlyWhatTheyShould() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("noahos-edit-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let idx = WorkspaceIndexer.build(root: WorkspaceIntegration.workspace)
        var readOnly: [String] = [], checked = 0, unchangedOK = 0, spliceOK = 0, bad: [String] = []
        for (i, note) in idx.notes.enumerated() {
            let source = WorkspaceIntegration.workspace.appendingPathComponent(note.id)
            guard let original = NoteWriter.read(source) else { bad.append("unreadable \(note.id)"); continue }
            guard case .editable(let text) = NoteContent.decode(original.data) else { readOnly.append(note.id); continue }
            guard i % 4 == 0 else { continue }          // edit a quarter of the workspace: ~530 real notes
            checked += 1
            let copy = work.appendingPathComponent("\(i).md")
            try original.data.write(to: copy)

            // 1. saving the untouched buffer must write nothing
            if case .unchanged = try NoteWriter.save(Data(text.utf8), to: copy, expecting: original.state.sha256) { unchangedOK += 1 } else { bad.append("rewrote \(note.id)") }

            // 2. a formatting edit in the middle of the note must change only that span
            let ns = text as NSString
            let caret = NSRange(location: ns.length / 2, length: 0)
            guard let edit = Formatting.toggle(.bullet, in: text, selection: caret) ?? Formatting.toggle(.heading(2), in: text, selection: caret) else { continue }
            let edited = Data(edit.applied(to: text).utf8)
            _ = try NoteWriter.save(edited, to: copy, expecting: original.state.sha256)
            let saved = try Data(contentsOf: copy)
            let a = [UInt8](original.data), b = [UInt8](saved)
            var p = 0; while p < min(a.count, b.count), a[p] == b[p] { p += 1 }
            var s = 0; while s < min(a.count, b.count) - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
            let touchedBytes = max(a.count - p - s, b.count - p - s)
            if saved == edited && touchedBytes <= 12 { spliceOK += 1 } else { bad.append("splice \(note.id) touched \(touchedBytes)") }
        }
        print("EDITING notes=\(idx.notes.count) readOnly=\(readOnly.count) \(readOnly.prefix(3)) checked=\(checked) unchangedSaves=\(unchangedOK) smallSplices=\(spliceOK)")
        #expect(bad.isEmpty, "\(bad.prefix(5))")
        #expect(readOnly.isEmpty, "notes that the editor would refuse: \(readOnly.prefix(5))")
    }
}

@Suite struct UnicodeLineTests {
    @Test func unicodeLineSeparatorsAreOrdinaryCharacters() {
        let t = "first\nCode skills\u{2028}\nlast"          // line ends with U+2028 before the newline
        let caret = NSRange(location: (t as NSString).range(of: "skills").location, length: 0)
        let edit = Formatting.toggle(.bullet, in: t, selection: caret)!
        #expect(edit.applied(to: t) == "first\n- Code skills\u{2028}\nlast")            // nothing lost
        let mid = "a\u{2028}b\u{85}c"
        #expect(Formatting.toggle(.bullet, in: mid, selection: NSRange(location: 2, length: 0))!.applied(to: mid) == "- a\u{2028}b\u{85}c")  // one Markdown line
        #expect(Formatting.returnKey(in: "- x\u{2028}y", caret: 5)?.applied(to: "- x\u{2028}y") == "- x\u{2028}y\n- ")
    }
}

@Suite struct EditsKeepWhatTheUserWroteTests {
    private func apply(_ e: TextEdit?, to t: String) -> String? { e?.applied(to: t) }

    @Test func otherBulletCharactersSurvive() {
        let star = "* [ ] a"
        #expect(apply(Formatting.toggleChecked(in: star, selection: NSRange(location: 0, length: 0)), to: star) == "* [x] a")
        #expect(apply(Formatting.returnKey(in: "* item", caret: 6), to: "* item") == "* item\n* ")
        #expect(apply(Formatting.returnKey(in: "+ [ ] t", caret: 7), to: "+ [ ] t") == "+ [ ] t\n+ [ ] ")
        // bullets that are already bullets are left alone when the rest of the selection is converted
        let mixed = "* a\nb"
        #expect(apply(Formatting.toggle(.bullet, in: mixed, selection: NSRange(location: 0, length: 5)), to: mixed) == "* a\n- b")
    }

    @Test func twoAdjacentSpansDoNotUnwrapAsOne() {
        let t = "**a** and **b**"
        let ns = t as NSString
        let edit = Formatting.toggle(.bold, in: t, selection: NSRange(location: 0, length: ns.length))
        #expect(edit.applied(to: t) == "**a and b**")           // one span over both, not a pair round two; never `a** and **b`
        #expect(Formatting.toggle(.bold, in: edit.applied(to: t), selection: edit.selection).applied(to: edit.applied(to: t)) == "a and b")
        let single = "**a**"
        #expect(Formatting.toggle(.bold, in: single, selection: NSRange(location: 0, length: 5)).applied(to: single) == "a")
    }
}

@Suite struct FolderPathTests {
    @Test func joinsAndSplits() {
        #expect(FolderPath.join("", "A") == "A" && FolderPath.join("A/B", "C") == "A/B/C")
        #expect(FolderPath.parent(of: "A/B/C") == "A/B" && FolderPath.parent(of: "A") == "")
        #expect(FolderPath.name(of: "A/B/C") == "C")
    }

    @Test func insideMeansItselfOrBelowAndNotAFolderWithTheSamePrefix() {
        #expect(FolderPath.isWithin("A", folder: "A") && FolderPath.isWithin("A/B/n.md", folder: "A"))
        #expect(!FolderPath.isWithin("AB", folder: "A") && !FolderPath.isWithin("", folder: "A"))
    }

    @Test func theStepsFromAFolderDownToOneInsideIt() {
        #expect(FolderPath.steps(from: "P/2026", to: "P/2026/A/B") == ["P/2026/A", "P/2026/A/B"])
        #expect(FolderPath.steps(from: "P/2026", to: "P/2026/A") == ["P/2026/A"])
        #expect(FolderPath.steps(from: "P/2026", to: "P/2026").isEmpty)      // the folder itself is the first screen, not a step
        #expect(FolderPath.steps(from: "P/2026", to: "P/2026x/A").isEmpty && FolderPath.steps(from: "P/2026", to: "").isEmpty)   // not inside it
    }

    @Test func followsAMove() {
        #expect(FolderPath.afterMoving("A", from: "A", to: "X/A") == "X/A")
        #expect(FolderPath.afterMoving("A/B/n.md", from: "A", to: "X/A") == "X/A/B/n.md")
        #expect(FolderPath.afterMoving("AB/n.md", from: "A", to: "X/A") == "AB/n.md")
    }

    @Test func aFolderCanMoveElsewhereButNotWhereItIsOrIntoItself() {
        #expect(FolderPath.canMove("A", into: "B") && FolderPath.canMove("A/B", into: ""))
        #expect(!FolderPath.canMove("A/B", into: "A"))        // already there
        #expect(!FolderPath.canMove("A", into: ""))
        #expect(!FolderPath.canMove("A", into: "A") && !FolderPath.canMove("A", into: "A/B"))
        #expect(FolderPath.canMove("A", into: "AB"))           // only a name that starts the same
    }
}

@Suite struct PluralTests {
    @Test func aCountIsSaidRightForOneAndForMany() {
        #expect(Plural.count(1, "meeting") == "1 meeting" && Plural.count(0, "meeting") == "0 meetings" && Plural.count(3, "meeting") == "3 meetings")
        #expect(Plural.count(2, "copy", plural: "copies") == "2 copies" && Plural.count(1, "copy", plural: "copies") == "1 copy")
        #expect(Plural.form(1, one: "it was", other: "they were") == "it was" && Plural.form(2, one: "it was", other: "they were") == "they were")
    }
}

@Suite struct LinkUpdateNoticeTests {
    @Test func saysWhatCouldNotBeUpdatedAndWhatWasNotChecked() {
        #expect(linkUpdateNotice(done: "Renamed", skipped: [], skippedContentCount: 0) == nil)
        #expect(linkUpdateNotice(done: "Moved", skipped: [], skippedContentCount: 3) == "3 notes are not downloaded from iCloud yet, so links in them were not checked.")
        let both = linkUpdateNotice(done: "Renamed", skipped: [(id: "Folder/Other.md", reason: "it is read-only")], skippedContentCount: 1)
        #expect(both == "Renamed, but links in these notes could not be updated: “Other.md” (it is read-only).\n\n1 note is not downloaded from iCloud yet, so links in it were not checked.")
    }
}
