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
    func index(_ paths: [String]) -> VaultIndex {
        var i = VaultIndex()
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
        let t = VaultIndexer.folderTree(counts: ["A": 3, "A/B": 2, "A/B/C": 1, "Z": 1])
        #expect(t.map(\.name) == ["A", "Z"])
        #expect(t[0].count == 3 && t[0].children?.first?.name == "B" && t[1].children == nil)
    }
}

/// Runs against the duplicate vault. Skipped when it is not present.
@Suite struct VaultIntegration {
    static let vault = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOAHOS_TEST_VAULT"] ?? NSHomeDirectory() + "/Documents/NoahOS-TestVault")
    static var present: Bool { FileManager.default.fileExists(atPath: vault.path) }

    static func fingerprint() -> [String: String] {
        var out: [String: String] = [:]
        let e = FileManager.default.enumerator(at: vault, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [])!
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]), v.isRegularFile == true else { continue }
            let h = u.pathExtension == "md" ? SHA256.hash(data: (try? Data(contentsOf: u)) ?? Data()).description : "-"
            out[u.path] = "\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(h)"
        }
        return out
    }

    @Test(.enabled(if: VaultIntegration.present)) func indexesEverythingAndChangesNothing() {
        let before = Self.fingerprint()
        let idx = VaultIndexer.build(root: Self.vault)
        var read = 0
        for n in idx.notes {
            let data = NoteReader.read(Self.vault.appendingPathComponent(n.id))
            #expect(data != nil, "unreadable: \(n.id)")
            if let data { read += 1; _ = EmbedFinder.find(in: String(decoding: data, as: UTF8.self)) }
        }
        let after = Self.fingerprint()
        #expect(before == after, "vault changed during indexing/reading")
        let mdOnDisk = before.keys.filter { $0.hasSuffix(".md") && !$0.contains("/.") }.count
        #expect(idx.notes.count == mdOnDisk)
        #expect(read == idx.notes.count)
        print("INDEX notes=\(idx.notes.count) folders(top)=\(idx.folders.count) tags=\(idx.tags.count) attachments=\(idx.attachmentPaths.count) skipped=\(idx.skippedContentCount) in \(String(format: "%.2f", idx.indexSeconds))s")
        print("TOP FOLDERS", idx.folders.map { "\($0.name)(\($0.count))" }.joined(separator: ", "))
        print("TOP TAGS", idx.tags.sorted { $0.count > $1.count }.prefix(8).map { "\($0.name)(\($0.count))" }.joined(separator: ", "))
    }

    @Test(.enabled(if: VaultIntegration.present)) func embedsResolveAcrossVault() {
        let idx = VaultIndexer.build(root: Self.vault)
        var total = 0, found = 0, ambiguous = 0, missing = 0
        var missingSamples: [String] = []
        for n in idx.notes {
            guard let data = NoteReader.read(Self.vault.appendingPathComponent(n.id)) else { continue }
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
        func title(_ daysAgo: Int) -> String { DateBuckets.title(for: cal.date(byAdding: .day, value: -daysAgo, to: now)!, now: now, calendar: cal) }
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
        #expect(EmbedFinder.find(in: t, vaultExtensions: ["custom"]).map(\.raw) == ["pic.png", "shot.HEIC", "x.custom"])
    }
    @Test func sameTargetDifferentSyntaxHasDistinctIDs() {
        let ids = EmbedFinder.find(in: "![[a.png]] ![](a.png)").map { ResolvedEmbed(ref: $0, resolution: .missing).id }
        #expect(Set(ids).count == 2)
    }
    @Test func futureDatesFallInToday() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
        let future = cal.date(from: DateComponents(year: 2027, month: 1, day: 3))!
        #expect(DateBuckets.title(for: future, now: now, calendar: cal) == "Today")
    }
    @Test func scanReusesTagsForUnchangedNotesAndStopsWhenCancelled() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("noahos-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("#alpha".utf8).write(to: dir.appendingPathComponent("a.md"))
        let first = VaultIndexer.build(root: dir)
        #expect(first.tags.map(\.name) == ["alpha"])
        // same size and modified date: tags come from `previous`, proven by planting a tag the file does not contain
        var planted = first
        let rec = first.notesByID["a.md"]!
        planted.notesByID["a.md"] = NoteRecord(id: rec.id, title: rec.title, folder: rec.folder, modified: rec.modified, created: rec.created,
                                               byteCount: rec.byteCount, tags: ["planted"], contentSkipped: false)
        #expect(VaultIndexer.build(root: dir, previous: planted).notes.first?.tags == ["planted"])
        #expect(VaultIndexer.build(root: dir, isCancelled: { true }).notes.isEmpty)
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
        let idx = VaultIndexer.build(root: link)
        #expect(idx.notes.map(\.id) == ["Folder/n.md"])
        #expect(idx.folders.map(\.name) == ["Folder"])
    }
}
