import Testing
import Foundation
@testable import NoahOSCore

@Suite struct WikiLinkTests {
    @Test func partsAreSplit() {
        let links = WikiLinkFinder.find(in: "a [[Note]] b [[Folder/Other#Head|shown]] c ![[Embedded]] d [[#Local]]")
        #expect(links.map(\.target) == ["Note", "Folder/Other", "Embedded", ""])
        #expect(links[1].heading == "Head" && links[1].alias == "shown")
        #expect(links[2].isEmbed && !links[0].isEmbed)
        #expect(links[3].target.isEmpty && links[3].heading == "Local")
    }

    @Test func targetRangeCoversOnlyTheTarget() {
        let text = "x [[Folder/Other#Head|shown]] y"
        let link = WikiLinkFinder.find(in: text).first!
        #expect((text as NSString).substring(with: link.targetRange) == "Folder/Other")
    }

    @Test func codeIsNotLinksButFrontmatterPropertiesAre() {
        let text = "---\nrelated: \"[[InFront]]\"\n---\n```\n[[InCode]]\n```\n`[[Span]]` [[Real]]"
        #expect(WikiLinkFinder.find(in: text).map(\.target) == ["InFront", "Real"])
    }

    @Test func anEscapedBarInATableIsNotPartOfTheTarget() {
        let text = "| [[Foo\\|Alias]] |"
        let link = WikiLinkFinder.find(in: text).first!
        #expect(link.target == "Foo" && link.alias == "Alias")
        #expect((text as NSString).substring(with: link.targetRange) == "Foo")
    }

    @Test func linkAtCaret() {
        let text = "ab [[Note]] cd"
        #expect(WikiLinkFinder.link(at: 6, in: text)?.target == "Note")
        #expect(WikiLinkFinder.link(at: 1, in: text) == nil)
    }

    @Test func headingJump() {
        let text = "intro\n## Plan: Q1\ntext\n```\n## Plan: Q2\n```\n### Résumé\n"
        #expect(WikiLinkFinder.headingRange("plan: q1", in: text) == NSRange(location: 6, length: 11))
        #expect(WikiLinkFinder.headingRange("Plan: Q2", in: text) == nil)          // inside code
        #expect(WikiLinkFinder.headingRange("resume", in: text) != nil)           // diacritics ignored
    }
}

@Suite struct LinkIndexTests {
    func index(_ files: [String: String]) -> WorkspaceIndex {
        let v = ScratchWorkspace()
        for (p, t) in files { v.write(p, t) }
        return WorkspaceIndexer.build(root: v.root)
    }

    @Test func resolutionRules() {
        let i = index(["Alpha.md": "", "Sub/Beta.md": "", "A/Same.md": "", "B/Deep/Same.md": "", "A/Other.md": "", "C/Other.md": "", "Plan v1.2.md": ""])
        #expect(i.resolveNote("alpha", from: "") == .found("Alpha.md"))
        #expect(i.resolveNote("Alpha.md", from: "Sub") == .found("Alpha.md"))
        #expect(i.resolveNote("Sub/Beta", from: "") == .found("Sub/Beta.md"))
        #expect(i.resolveNote("Beta", from: "") == .found("Sub/Beta.md"))
        #expect(i.resolveNote("Plan v1.2", from: "") == .found("Plan v1.2.md"))
        #expect(i.resolveNote("Same", from: "B/Deep") == .found("B/Deep/Same.md"))     // beside the linking note
        #expect(i.resolveNote("Same", from: "") == .found("A/Same.md"))                // else nearest the root
        #expect(i.resolveNote("Other", from: "") == .ambiguous(["A/Other.md", "C/Other.md"]))   // a tie is never guessed
        #expect(i.resolveNote("Nope", from: "") == .missing)
        #expect(i.resolveNote("", from: "") == .missing)
    }

    @Test func backlinks() {
        let i = index(["A.md": "see [[B]] and [[B#h]] and [[b|again]]", "B.md": "self [[B]] and [[C]]", "C.md": "```\n[[B]]\n```", "pic.png": ""])
        #expect(i.backlinks["B.md"] == ["A.md"])        // once, however many links; a note's link to itself does not count
        #expect(i.backlinks["C.md"] == ["B.md"])        // a link inside code is not a link
        #expect(i.backlinks["A.md"] == nil)
    }

    @Test func unicodeNames() {
        let i = index(["Café Notes.md": "", "Link.md": "[[Cafe\u{301} Notes]]"])     // typed decomposed, stored composed
        #expect(i.backlinks["Café Notes.md"] == ["Link.md"])
    }

    @Test func unchangedNotesKeepTheirLinksAndText() {
        let v = ScratchWorkspace()
        v.write("A.md", "[[B]]"); v.write("B.md", "text")
        let first = WorkspaceIndexer.build(root: v.root)
        let second = WorkspaceIndexer.build(root: v.root, previous: first)
        #expect(second.links["A.md"] == ["B"] && second.texts["B.md"] == "text" && second.backlinks == first.backlinks)
    }
}

@Suite struct ConflictFlagTests {
    private func marked() -> (ScratchWorkspace, WorkspaceIndex) {
        let v = ScratchWorkspace()
        v.write("A.md", "one"); v.write("B.md", "two")
        // a scratch workspace is not in iCloud, so nothing in it has conflicting versions: this note is marked as if it had
        let first = WorkspaceIndexer.build(root: v.root)
        return (v, first.applying(conflictFlags: ["A.md": true])!)
    }

    @Test func aScanThatChecksOnlyWhatChangedKeepsTheFlagOfANoteThatDidNot() {
        let (v, previous) = marked()
        let scan = WorkspaceIndexer.build(root: v.root, previous: previous, conflicts: .changedOnly)
        #expect(scan.notesByID["A.md"]?.hasConflictingVersions == true && scan.notesByID["B.md"]?.hasConflictingVersions == false)
        #expect(scan.notes.first { $0.id == "A.md" }?.hasConflictingVersions == true)
    }

    @Test func aScanThatChecksEverythingAsksAgain() {
        let (v, previous) = marked()
        #expect(WorkspaceIndexer.build(root: v.root, previous: previous).notesByID["A.md"]?.hasConflictingVersions == false)
    }

    @Test func aNoteThatChangedIsAskedAboutAgain() {
        let (v, previous) = marked()
        v.write("A.md", "one, and more")
        #expect(WorkspaceIndexer.build(root: v.root, previous: previous, conflicts: .changedOnly).notesByID["A.md"]?.hasConflictingVersions == false)
    }

    @Test func aNewNoteIsAskedAbout() {
        let (v, previous) = marked()
        v.write("C.md", "new")
        let scan = WorkspaceIndexer.build(root: v.root, previous: previous, conflicts: .changedOnly)
        #expect(scan.notesByID["C.md"]?.hasConflictingVersions == false && scan.notesByID["A.md"]?.hasConflictingVersions == true)
    }

    @Test func theFlagsAreFoundForEveryNoteAndPutInTheIndex() async {
        let (v, previous) = marked()
        let flags = await WorkspaceIndexer.conflictFlags(root: v.root, notes: previous.notes)
        #expect(flags == ["A.md": false, "B.md": false])
        let cleared = previous.applying(conflictFlags: flags)
        #expect(cleared?.notesByID["A.md"]?.hasConflictingVersions == false && cleared?.notes.allSatisfy { !$0.hasConflictingVersions } == true)
        #expect(cleared?.applying(conflictFlags: flags) == nil)       // nothing left to change
        #expect(previous.applying(conflictFlags: ["Gone.md": true]) == nil)       // a note the index no longer has
    }

    @Test func aSnapshotKeepsTheFlagsSoALaunchDoesNotAskAgain() {
        let (v, previous) = marked()
        let directory = v.root.appendingPathComponent("snapshots")
        WorkspaceSnapshot.save(previous, for: v.root, in: directory); WorkspaceSnapshot.flush()
        let launched = WorkspaceSnapshot.load(for: v.root, in: directory)!
        #expect(WorkspaceIndexer.build(root: v.root, previous: launched, conflicts: .changedOnly).notesByID["A.md"]?.hasConflictingVersions == true)
    }
}

@Suite struct SearchTests {
    func index() -> WorkspaceIndex {
        let v = ScratchWorkspace()
        v.write("Roadmap.md", "Quarterly plan\nShip the Café redesign")
        v.write("Notes/Cafe menu.md", "espresso")
        v.write("Meeting.md", "talked about the roadmap and the redesign")
        v.write("Other.md", "unrelated")
        return WorkspaceIndexer.build(root: v.root)
    }

    @Test func titleMatchesComeFirstAndEveryWordMustMatch() {
        let i = index()
        #expect(NoteSearch.search("roadmap", in: i).map(\.id) == ["Roadmap.md", "Meeting.md"])
        #expect(Set(NoteSearch.search("roadmap redesign", in: i).map(\.id)) == ["Roadmap.md", "Meeting.md"])
        #expect(NoteSearch.search("roadmap espresso", in: i).isEmpty)
        #expect(NoteSearch.search("   ", in: i).isEmpty)
    }

    @Test func caseAccentsAndSnippets() {
        let i = index()
        #expect(Set(NoteSearch.search("CAFE", in: i).map(\.id)) == ["Notes/Cafe menu.md", "Roadmap.md"])    // Café matches cafe
        let hit = NoteSearch.search("redesign", in: i).first { $0.id == "Roadmap.md" }!
        #expect(hit.snippet == "Ship the Café redesign" && !hit.inTitle)
    }

    @Test func snippetsAreTrimmedAroundTheMatch() {
        let text = String(repeating: "word ", count: 60) + "needle " + String(repeating: "tail ", count: 60)
        let s = NoteSearch.snippet(in: text, at: text.range(of: "needle")!.lowerBound)
        #expect(s.hasPrefix("…") && s.hasSuffix("…") && s.contains("needle") && s.count < 200)
    }
}

/// Against the duplicate workspace; skipped when it is not there.
@Suite(.enabled(if: WorkspaceIntegration.present)) struct LinkAndSearchIntegration {
    @Test func realWorkspaceLinksAndSearchAreFast() {
        let t0 = Date()
        let index = WorkspaceIndexer.build(root: WorkspaceIntegration.workspace)
        let indexSeconds = Date().timeIntervalSince(t0)

        let resolved = index.links.values.joined().filter { target in
            if case .found = index.resolveNote(target, from: "") { return true } else { return false }
        }.count
        let total = index.links.values.joined().count
        let withBacklinks = index.backlinks.count

        var worst = 0.0
        for query in ["design", "roadmap review", "granola", "zzzz-not-there", "the"] {
            let s = Date()
            let hits = NoteSearch.search(query, in: index)
            let elapsed = Date().timeIntervalSince(s)
            worst = max(worst, elapsed)
            print("SEARCH \(query): \(hits.count) hits in \(Int(elapsed * 1000)) ms")
        }
        print("INDEX \(index.notes.count) notes in \(String(format: "%.2f", indexSeconds)) s; links \(total) (\(resolved) resolve to a note); \(withBacklinks) notes have backlinks")
        #expect(index.notes.count > 1000 && total > 0)
        #expect(worst < 1.0, "search must stay interactive")
    }
}

@Suite struct LinkURLTests {
    @Test func targetsSurviveTheRoundTrip() {
        for (t, h) in [("Plain", nil), ("Café & Co/Plan v1.2", "Q1 #goals?"), ("日本語", "見出し"), ("a b", nil)] as [(String, String?)] {
            let url = WikiLinkURL.make(target: t, heading: h)!
            let parsed = WikiLinkURL.parse(url)!
            #expect(parsed.target == t && parsed.heading == h)
        }
        #expect(WikiLinkURL.parse(URL(string: "https://example.com")!) == nil)
    }
}

@MainActor @Suite struct ConflictFlagCheckTests {
    @Test func everyNoteIsAskedAboutOnceInTheIntervalAndAgainAfterAReset() async {
        let v = ScratchWorkspace()
        v.write("A.md", "one")
        let notes = WorkspaceIndexer.build(root: v.root).notes
        let check = ConflictFlagCheck()
        var given: [[String: Bool]] = []
        func ask() { check.runIfDue(root: v.root, notes: notes) { given.append($0) } }
        func waitFor(_ count: Int) async { for _ in 0..<500 where given.count < count { try? await Task.sleep(for: .milliseconds(10)) } }

        ask()
        await waitFor(1)
        #expect(given == [["A.md": false]])
        ask()                                                  // not due yet
        try? await Task.sleep(for: .milliseconds(100))
        #expect(given.count == 1)
        check.reset()                                          // another workspace, or the same one opened again
        ask()
        await waitFor(2)
        #expect(given.count == 2)
    }
}

@Suite struct IndexContentTests {
    @Test func aScanThatFoundNothingNewShowsTheWorkspaceAsItWas() {
        let v = ScratchWorkspace()
        v.write("A.md", "one [[B]] #tag"); v.write("Sub/B.md", "two"); v.write("pic.png", "x")
        let first = WorkspaceIndexer.build(root: v.root)
        let again = WorkspaceIndexer.build(root: v.root, previous: first, conflicts: .changedOnly)
        #expect(again.hasSameContent(as: first))
        let fresh = WorkspaceIndexer.build(root: v.root)       // read from nothing: new strings, the same workspace (and not the same time to make)
        #expect(fresh.hasSameContent(as: first))
    }

    @Test func anythingTheListsOrSearchShowChangesIt() {
        let v = ScratchWorkspace()
        v.write("A.md", "one"); v.write("Sub/B.md", "two")
        let first = WorkspaceIndexer.build(root: v.root)
        v.write("A.md", "one, edited")                                   // a text
        #expect(!WorkspaceIndexer.build(root: v.root, previous: first, conflicts: .changedOnly).hasSameContent(as: first))
        v.write("A.md", "one")
        v.write("C.md", "three")                                          // a note
        #expect(!WorkspaceIndexer.build(root: v.root).hasSameContent(as: first))
        try? FileManager.default.removeItem(at: v.root.appendingPathComponent("C.md"))
        v.write("Other/pic.png", "x")                                     // a file that is not a note
        #expect(!WorkspaceIndexer.build(root: v.root).hasSameContent(as: first))
    }

    @Test func aFolderOutsideICloudHasNoVersionsFromAnotherDeviceToFind() {
        #expect(!ICloudFile.isInICloud(ScratchWorkspace().root))
    }
}
