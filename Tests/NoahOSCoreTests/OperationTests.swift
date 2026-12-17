import Testing
import Foundation
@testable import NoahOSCore

@Suite struct NameTests {
    @Test func validNames() throws {
        #expect(try VaultOperations.validName("  Plan 2026 ") == "Plan 2026")
        #expect(try VaultOperations.validName("Café ☕") == "Café ☕")
        for bad in ["", "   ", "a/b", "a:b", ".hidden", String(repeating: "x", count: 300)] {
            #expect(throws: OperationError.self) { try VaultOperations.validName(bad) }
        }
    }

    @Test func aTypedExtensionIsNotDoubled() throws {
        #expect(try VaultOperations.validNoteName("Plan.md") == "Plan")
        #expect(try VaultOperations.validNoteName("Plan.MD ") == "Plan")
        #expect(try VaultOperations.validNoteName("v1.2") == "v1.2")
        #expect(throws: OperationError.self) { try VaultOperations.validNoteName(".md") }
    }
}

@Suite struct CreateTests {
    @Test func newNotesNeverOverwrite() throws {
        let v = ScratchVault()
        v.write("Sub/Untitled.md", "mine")
        #expect(try VaultOperations.createNote(titled: "Untitled", inFolder: "Sub", root: v.root) == "Sub/Untitled 2.md")
        #expect(try VaultOperations.createNote(titled: "Untitled", inFolder: "Sub", root: v.root) == "Sub/Untitled 3.md")
        #expect(v.read("Sub/Untitled.md") == "mine")
        #expect(try VaultOperations.createNote(titled: "Top", inFolder: "", root: v.root, contents: Data("hi".utf8)) == "Top.md")
        #expect(v.read("Top.md") == "hi")
    }

    @Test func anExactNameIsAnErrorNotASuffix() throws {
        let v = ScratchVault()
        #expect(try VaultOperations.createNote(titled: "Today", inFolder: "J", root: v.root, uniquely: false) == "J/Today.md")
        #expect(throws: OperationError.alreadyExists("Today")) { try VaultOperations.createNote(titled: "Today", inFolder: "J", root: v.root, uniquely: false) }
        #expect(!v.exists("J/Today 2.md"))
    }

    @Test func foldersAndInvalidNames() throws {
        let v = ScratchVault()
        #expect(try VaultOperations.createFolder(named: "Ideas", inFolder: "", root: v.root) == "Ideas")
        #expect(try VaultOperations.createFolder(named: "Deep", inFolder: "Ideas", root: v.root) == "Ideas/Deep")
        #expect(throws: OperationError.alreadyExists("Ideas")) { try VaultOperations.createFolder(named: "Ideas", inFolder: "", root: v.root) }
        #expect(throws: OperationError.self) { try VaultOperations.createNote(titled: "a/b", inFolder: "", root: v.root) }
    }
}

@Suite struct DailyNoteTests {
    @Test func pathUsesTheCurrentYear() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = cal.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 23, minute: 30))!
        #expect(DailyNote.path(for: date, settings: DailyNoteSettings(), calendar: cal) == "2027/2027-01-03.md")
        #expect(DailyNote.path(for: date, settings: DailyNoteSettings(folder: "Journal/{yyyy}", template: nil), calendar: cal) == "Journal/2027/2027-01-03.md")
        #expect(DailyNote.path(for: date, settings: DailyNoteSettings(folder: "", template: nil), calendar: cal) == "2027-01-03.md")
        // a folder setting cannot lead out of the vault
        #expect(DailyNote.path(for: date, settings: DailyNoteSettings(folder: "../../x/{yyyy}", template: nil), calendar: cal) == "x/2027/2027-01-03.md")
    }
}

@Suite struct StateTests {
    @Test func roundTripAndDefaults() throws {
        let v = ScratchVault()
        #expect(try VaultStateFile.load(from: v.root).state == VaultState())
        var s = VaultState()
        s.togglePin("A.md"); s.togglePin("B.md"); s.setSort(.title, forFolder: "Projects")
        try VaultStateFile.save(s, to: v.root)
        let loaded = try VaultStateFile.load(from: v.root)
        #expect(loaded.state == s && !loaded.recovered)
        #expect(loaded.state.sort(forFolder: "Projects") == .title && loaded.state.sort(forFolder: "Other") == .modified)
    }

    @Test func pinsFollowRenamesAndDeletes() {
        var s = VaultState(); s.pins = ["A.md", "B.md"]
        s.renamed("A.md", to: "C.md"); #expect(s.pins == ["C.md", "B.md"])
        s.removed("B.md"); #expect(s.pins == ["C.md"])
        s.togglePin("C.md"); #expect(s.pins.isEmpty)
    }

    @Test func anUnreadableFileIsSetAsideNotOverwritten() throws {
        let v = ScratchVault()
        v.write(".noahos/state.json", "{ not json")
        let loaded = try VaultStateFile.load(from: v.root)
        #expect(loaded.recovered && loaded.state == VaultState())
        #expect(!v.exists(".noahos/state.json"))
        let kept = try FileManager.default.contentsOfDirectory(atPath: v.root.appendingPathComponent(".noahos").path)
        #expect(kept.count == 1 && v.read(".noahos/" + kept[0]) == "{ not json")
    }

    @Test func missingKeysAndUnknownSortsKeepTheRest() throws {
        let v = ScratchVault()
        v.write(".noahos/state.json", #"{"pins":["A.md"],"sortByFolder":{"X":"title","Y":"someday"},"dailyNote":{"folder":"Days"}}"#)
        let loaded = try VaultStateFile.load(from: v.root)
        #expect(!loaded.recovered)
        #expect(loaded.state.pins == ["A.md"] && loaded.state.sortByFolder == ["X": .title])
        #expect(loaded.state.dailyNote.folder == "Days" && loaded.state.dailyNote.template == DailyNoteSettings().template)
    }

    @Test func aFileThatCannotBeReadIsAnErrorNotDefaults() throws {
        let v = ScratchVault()
        v.write(".noahos/state.json", "{}")
        let file = VaultStateFile.url(in: v.root)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(throws: (any Error).self) { try VaultStateFile.load(from: v.root) }
        #expect(v.exists(".noahos/state.json"))
    }

    @Test func stateFolderIsNotIndexed() throws {
        let v = ScratchVault()
        v.write("A.md", "x")
        try VaultStateFile.save(VaultState(), to: v.root)
        #expect(VaultIndexer.build(root: v.root).notes.map(\.id) == ["A.md"])
    }
}

@Suite struct ListingTests {
    func note(_ id: String, _ days: Double) -> NoteRecord {
        let d = Date(timeIntervalSince1970: 1_800_000_000 - days * 86_400)
        return NoteRecord(id: id, title: (id as NSString).deletingPathExtension, folder: "", modified: d, created: d, byteCount: 0, tags: [], contentSkipped: false)
    }

    @Test func pinnedNotesComeFirstInPinOrder() {
        let notes = [note("a.md", 1), note("b.md", 2), note("c.md", 3)]
        let groups = NoteListing.groups(notes, sort: .modified, pinned: ["c.md", "gone.md", "a.md"], now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(groups.first?.title == "Pinned" && groups.first?.notes.map(\.id) == ["c.md", "a.md"])
        #expect(groups.dropFirst().flatMap(\.notes).map(\.id) == ["b.md"])          // a pinned note is not repeated below
    }

    @Test func titleSortHasOneSection() {
        let notes = [note("b 10.md", 1), note("b 2.md", 2), note("a.md", 3)]
        let groups = NoteListing.groups(notes, sort: .title, pinned: [])
        #expect(groups.count == 1 && groups[0].title.isEmpty && groups[0].notes.map(\.id) == ["a.md", "b 2.md", "b 10.md"])
    }
}

@Suite struct RenameTests {
    func vault() -> (ScratchVault, VaultIndex) {
        let v = ScratchVault()
        v.write("Old.md", "self [[Old]] and [[old#Head|me]]")
        v.write("A.md", "name [[Old]] alias [[Old|shown]] head [[Old#Part]] embed ![[Old]] path [[Old.md]] lower [[old]] end")
        v.write("Sub/B.md", "path [[Old]] and [[Sub/Other]]")
        v.write("Sub/Other.md", "[[Old]] stays pointed here: [[Other]]")
        v.write("Unrelated.md", "[[Nothing]] and [[Older]] and ```[[Old]]```\n```\n[[Old]]\n```\n")
        return (v, VaultIndexer.build(root: v.root))
    }

    @Test func linksFollowTheRenameAndNothingElseChanges() throws {
        let (v, index) = vault()
        let result = try NoteRenamer.rename("Old.md", to: "New Name", root: v.root, index: index)
        #expect(result.newID == "New Name.md" && !v.exists("Old.md") && v.exists("New Name.md"))
        #expect(result.skipped.isEmpty)
        #expect(v.read("A.md") == "name [[New Name]] alias [[New Name|shown]] head [[New Name#Part]] embed ![[New Name]] path [[New Name.md]] lower [[New Name]] end")
        #expect(v.read("Sub/B.md") == "path [[New Name]] and [[Sub/Other]]")
        #expect(v.read("New Name.md") == "self [[New Name]] and [[New Name#Head|me]]")          // the note's own links too
        #expect(v.read("Sub/Other.md") == "[[New Name]] stays pointed here: [[Other]]")
        #expect(v.read("Unrelated.md") == "[[Nothing]] and [[Older]] and ```[[Old]]```\n```\n[[Old]]\n```\n")   // untouched, byte for byte
        #expect(Set(result.rewritten) == ["A.md", "Sub/B.md", "New Name.md", "Sub/Other.md"])
    }

    @Test func linksInPropertiesAndTablesFollowTheRename() throws {
        let v = ScratchVault()
        v.write("Old.md", "")
        v.write("P.md", "---\nrelated: \"[[Old]]\"\n---\n| a |\n|---|\n| [[Old\\|shown]] |\n")
        let result = try NoteRenamer.rename("Old.md", to: "New", root: v.root, index: VaultIndexer.build(root: v.root))
        #expect(result.rewritten == ["P.md"])
        #expect(v.read("P.md") == "---\nrelated: \"[[New]]\"\n---\n| a |\n|---|\n| [[New\\|shown]] |\n")
    }

    @Test func aCaseOnlyChangeRenamesTheSameFile() throws {
        let v = ScratchVault()
        v.write("Plan.md", "body")
        #expect(try VaultOperations.rename("Plan.md", to: "plan", root: v.root) == "plan.md")
        let names = try FileManager.default.contentsOfDirectory(atPath: v.root.path)
        #expect(names == ["plan.md"] && v.read("plan.md") == "body")       // no leftover temporary name
    }

    @Test func aTypedExtensionDoesNotMakeANameWithTwo() throws {
        let v = ScratchVault()
        v.write("Plan.md", "")
        #expect(try VaultOperations.rename("Plan.md", to: "Other.md", root: v.root) == "Other.md")
    }

    @Test func pathLinksStayPaths() throws {
        let v = ScratchVault()
        v.write("Sub/Old.md", ""); v.write("Sub/Elsewhere/Old.md", "")
        v.write("A.md", "[[Sub/Old]] [[Sub/Old.md]] [[Elsewhere/Old]]")
        let result = try NoteRenamer.rename("Sub/Old.md", to: "Fresh", root: v.root, index: VaultIndexer.build(root: v.root))
        #expect(result.newID == "Sub/Fresh.md")
        #expect(v.read("A.md") == "[[Sub/Fresh]] [[Sub/Fresh.md]] [[Elsewhere/Old]]")
    }

    @Test func aNameSharedWithAnotherNoteBecomesAPath() throws {
        let v = ScratchVault()
        v.write("A/Draft.md", ""); v.write("B/Final.md", "")
        v.write("Index.md", "[[Draft]]")
        let result = try NoteRenamer.rename("A/Draft.md", to: "Final", root: v.root, index: VaultIndexer.build(root: v.root))
        #expect(result.newID == "A/Final.md")
        #expect(v.read("Index.md") == "[[A/Final]]")        // "[[Final]]" would now be ambiguous
    }

    @Test func linksToAnotherNoteWithTheSameNameAreLeftAlone() throws {
        let v = ScratchVault()
        v.write("A/Same.md", ""); v.write("B/Same.md", "")
        v.write("B/Reader.md", "[[Same]]")           // resolves to B/Same.md, beside it
        v.write("Top.md", "[[A/Same]]")
        _ = try NoteRenamer.rename("A/Same.md", to: "Renamed", root: v.root, index: VaultIndexer.build(root: v.root))
        #expect(v.read("B/Reader.md") == "[[Same]]" && v.read("Top.md") == "[[A/Renamed]]")
    }

    @Test func caseOnlyRename() throws {
        let v = ScratchVault()
        v.write("note.md", "x"); v.write("Ref.md", "[[note]]")
        let result = try NoteRenamer.rename("note.md", to: "Note", root: v.root, index: VaultIndexer.build(root: v.root))
        #expect(result.newID == "Note.md" && v.read("Ref.md") == "[[Note]]")
        #expect(VaultIndexer.build(root: v.root).notes.map(\.id).sorted() == ["Note.md", "Ref.md"])
    }

    @Test func refusesToOverwriteAndKeepsEverything() throws {
        let (v, index) = vault()
        #expect(throws: OperationError.alreadyExists("A")) { try NoteRenamer.rename("Old.md", to: "A", root: v.root, index: index) }
        #expect(v.exists("Old.md") && v.read("A.md")!.contains("[[Old]]"))
        #expect(try NoteRenamer.rename("Old.md", to: "Old", root: v.root, index: index).newID == "Old.md")
    }

    @Test func aNoteThatCannotBeRewrittenIsReportedNotTouched() throws {
        let v = ScratchVault()
        v.write("Old.md", "")
        v.write("Ok.md", "[[Old]]")
        let bad = v.root.appendingPathComponent("Binary.md")
        let bytes = Data("[[Old]]".utf8) + Data([0xFF, 0xFE])         // not valid UTF-8: opens read-only, so it is never rewritten
        try bytes.write(to: bad)
        let result = try NoteRenamer.rename("Old.md", to: "New", root: v.root, index: VaultIndexer.build(root: v.root))
        #expect(result.rewritten == ["Ok.md"] && result.skipped.map(\.id) == ["Binary.md"])
        #expect(try Data(contentsOf: bad) == bytes)
    }
}
