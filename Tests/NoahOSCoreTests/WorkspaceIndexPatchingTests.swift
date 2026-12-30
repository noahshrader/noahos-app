import Testing
import Foundation
@testable import NoahOSCore

/// The patched index must be what a scan of the workspace would give: each test does the operation on disk (the real one, links rewritten), scans,
/// and compares with the patch made from the index before it.
@Suite struct WorkspaceIndexPatchingTests {
    /// A workspace with notes that link to each other every way a link can be written, tags, a picture and two notes of one name.
    private func workspace() -> ScratchWorkspace {
        let v = ScratchWorkspace()
        v.write("Areas/Health/Sleep.md", "# Sleep\n#health #sleep\nSee [[Running]], [[Areas/Health/Running]] and [[Running.md|run]] and [[Plan#Goals]].\n![[pic.png]]\n")
        v.write("Areas/Health/Running.md", "Back to [[Sleep]] and [[Running]]. #health\n")
        v.write("Areas/Plan.md", "## Goals\nSleep: [[Sleep]]. Other: [[Notes]]. Nothing: [[Nowhere]].\n")
        v.write("Projects/Alpha/Notes.md", "A note of its own. [[Sleep]] [[Plan]]\n")
        v.write("Projects/Beta/Notes.md", "Another with the same name. [[Alpha/Notes]]\n")
        v.write("Archive/Old.md", "Old. #old\n")
        v.write("Top.md", "At the top. [[Sleep]]\n")
        v.write("_attachments/pic.png", "png")
        return v
    }

    /// Everything a scan decides, apart from the dates of notes (a rewrite of a note's links changes its file's).
    private func expectSame(_ a: WorkspaceIndex, _ b: WorkspaceIndex, sourceLocation: SourceLocation = #_sourceLocation) {
        func shape(_ i: WorkspaceIndex) -> [String] { i.notes.map { "\($0.id)|\($0.title)|\($0.folder)|\($0.tags)|\($0.contentSkipped)" }.sorted() }
        func names(_ i: WorkspaceIndex) -> [String: [String]] { i.noteIDsByName.mapValues { $0.sorted() }.filter { !$0.value.isEmpty } }
        #expect(shape(a) == shape(b), sourceLocation: sourceLocation)
        #expect(Set(a.notesByID.keys) == Set(b.notesByID.keys), sourceLocation: sourceLocation)
        #expect(a.notesByID.mapValues(\.title) == b.notesByID.mapValues(\.title), sourceLocation: sourceLocation)
        #expect(a.links == b.links, sourceLocation: sourceLocation)
        #expect(a.imageRefs == b.imageRefs, sourceLocation: sourceLocation)
        #expect(a.texts == b.texts, sourceLocation: sourceLocation)
        #expect(a.foldedTexts == b.foldedTexts, sourceLocation: sourceLocation)
        #expect(a.foldedTitles == b.foldedTitles, sourceLocation: sourceLocation)
        #expect(a.noteIDsByPathKey == b.noteIDsByPathKey, sourceLocation: sourceLocation)
        #expect(names(a) == names(b), sourceLocation: sourceLocation)
        #expect(a.backlinks == b.backlinks, sourceLocation: sourceLocation)
        #expect(a.skippedContentCount == b.skippedContentCount, sourceLocation: sourceLocation)
        #expect(a.folders == b.folders, sourceLocation: sourceLocation)
        #expect(a.tags == b.tags, sourceLocation: sourceLocation)
    }

    @Test func aRenameIsWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let result = try NoteRenamer.rename("Areas/Health/Running.md", to: "Jogging", root: v.root, index: before)
        #expect(result.newID == "Areas/Health/Jogging.md")
        expectSame(before.moving([result.newID.replacingOccurrences(of: "Jogging", with: "Running"): result.newID]), WorkspaceIndexer.build(root: v.root))
    }

    @Test func aMoveIsWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let result = try NoteRenamer.move("Areas/Health/Sleep.md", into: "Archive", root: v.root, index: before)
        expectSame(before.moving(["Areas/Health/Sleep.md": result.newID]), WorkspaceIndexer.build(root: v.root))
        #expect(result.newID == "Archive/Sleep.md")
    }

    @Test func aNameAnotherNoteHasMakesLinksSayWhichByPath() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let result = try NoteRenamer.rename("Areas/Plan.md", to: "Notes", root: v.root, index: before)     // two notes called Notes now
        expectSame(before.moving(["Areas/Plan.md": result.newID]), WorkspaceIndexer.build(root: v.root))
    }

    @Test func aCaseOnlyRenameIsWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let result = try NoteRenamer.rename("Top.md", to: "TOP", root: v.root, index: before)
        expectSame(before.moving(["Top.md": result.newID]), WorkspaceIndexer.build(root: v.root))
    }

    @Test func aTrashIsWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        try FileManager.default.removeItem(at: v.root.appendingPathComponent("Areas/Health/Sleep.md"))
        let patched = before.removing(["Areas/Health/Sleep.md"])
        expectSame(patched, WorkspaceIndexer.build(root: v.root))
        #expect(patched.backlinks["Areas/Health/Sleep.md"] == nil && patched.notesByID["Areas/Health/Sleep.md"] == nil)
    }

    @Test func theLastNoteOfAFolderTakesTheFolderWithIt() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        try FileManager.default.removeItem(at: v.root.appendingPathComponent("Archive/Old.md"))
        let patched = before.removing(["Archive/Old.md"])
        expectSame(patched, WorkspaceIndexer.build(root: v.root))
        #expect(!patched.folders.paths.contains("Archive") && !patched.tags.contains { $0.name == "old" })
    }

    @Test func aNewNoteIsWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let text = "Fresh. #health and a link to [[Sleep]]\n"
        let id = try WorkspaceOperations.createNote(titled: "Fresh", inFolder: "Areas/Health", root: v.root, contents: Data(text.utf8))
        let scanned = WorkspaceIndexer.build(root: v.root)
        let made = scanned.notesByID[id]!
        expectSame(before.adding(made, text: text), scanned)
        // a record without tags is given those of its text
        let blank = NoteRecord(id: id, title: "Fresh", folder: "Areas/Health", modified: made.modified, created: made.created, byteCount: text.utf8.count, tags: [], contentSkipped: false)
        expectSame(before.adding(blank, text: text), scanned)
    }

    @Test func aNewNoteInAFolderThatIsNotThereYetMakesTheFolder() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let id = try WorkspaceOperations.createNote(titled: "First", inFolder: "Fresh/Deep", root: v.root)
        let scanned = WorkspaceIndexer.build(root: v.root)
        expectSame(before.adding(scanned.notesByID[id]!, text: ""), scanned)
        #expect(scanned.folders.paths.contains("Fresh/Deep"))
    }

    @Test func aPatchAppliedAgainChangesNothing() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        _ = try NoteRenamer.move("Areas/Health/Running.md", into: "Archive", root: v.root, index: before)
        let moves = ["Areas/Health/Running.md": "Archive/Running.md"]
        let scanned = WorkspaceIndexer.build(root: v.root)
        expectSame(scanned.moving(moves), scanned)                         // the disk is ahead of the patch: the move is already in
        expectSame(before.moving(moves).moving(moves), before.moving(moves))
        expectSame(before.removing(["Nothing.md"]), before)                // a note that is not there
    }

    @Test func aPatchLeavesTheIndexItWasMadeFromAlone() {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        _ = before.moving(["Top.md": "Archive/Top.md"])
        _ = before.removing(["Top.md"])
        #expect(before.notesByID["Top.md"] != nil && before.notes.count == 7)
    }

    @Test func linksToAMovedNoteStillLeadThereInTheBacklinks() {
        let v = workspace()
        let moved = WorkspaceIndexer.build(root: v.root).moving(["Areas/Health/Sleep.md": "Archive/Sleep.md"])
        #expect(moved.backlinks["Archive/Sleep.md"]?.contains("Top.md") == true)
        #expect(moved.backlinks["Areas/Health/Sleep.md"] == nil)
        #expect(moved.texts["Top.md"]?.contains("[[Sleep]]") == true)       // still a bare name, still unambiguous
    }

    // MARK: Links that change meaning because another note of the name came, went or moved

    /// Makes the note on disk, as a scan then finds it, and returns the index before and the one patched from it.
    private func made(_ title: String, inFolder folder: String, text: String, in v: ScratchWorkspace) throws -> (patched: WorkspaceIndex, scanned: WorkspaceIndex, before: WorkspaceIndex) {
        let before = WorkspaceIndexer.build(root: v.root)
        let id = try WorkspaceOperations.createNote(titled: title, inFolder: folder, root: v.root, contents: Data(text.utf8))
        let scanned = WorkspaceIndexer.build(root: v.root)
        return (before.adding(scanned.notesByID[id]!, text: text), scanned, before)
    }

    @Test func aNoteMadeForALinkThatLeadNowhereGetsItsBacklinks() throws {
        let v = workspace()
        let (patched, scanned, _) = try made("Nowhere", inFolder: "Areas", text: "Here at last.\n", in: v)
        expectSame(patched, scanned)
        #expect(patched.backlinks["Areas/Nowhere.md"] == ["Areas/Plan.md"])
    }

    @Test func aSecondNoteOfANameAtTheTopTakesTheLinksThatNameIt() throws {
        let v = workspace()
        let (patched, scanned, before) = try made("Sleep", inFolder: "", text: "A second Sleep, at the top.\n", in: v)
        expectSame(patched, scanned)
        #expect(before.backlinks["Areas/Health/Sleep.md"]?.contains("Top.md") == true)
        #expect(patched.backlinks["Sleep.md"]?.contains("Top.md") == true)         // the shallowest of two notes of a name is the one a bare name means
        #expect(patched.backlinks["Areas/Health/Sleep.md"] == nil)
    }

    @Test func trashingOneOfTwoNotesOfANameLeavesTheLinksToTheOther() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        try FileManager.default.removeItem(at: v.root.appendingPathComponent("Projects/Alpha/Notes.md"))
        let patched = before.removing(["Projects/Alpha/Notes.md"])
        expectSame(patched, WorkspaceIndexer.build(root: v.root))
        #expect(patched.backlinks["Projects/Beta/Notes.md"]?.contains("Areas/Plan.md") == true)        // [[Notes]] was ambiguous, and is not now
    }

    @Test func movingANoteBesideTheOneThatLinksToItsNameTakesTheLink() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        let result = try NoteRenamer.move("Projects/Beta/Notes.md", into: "Areas", root: v.root, index: before)
        expectSame(before.moving(["Projects/Beta/Notes.md": result.newID]), WorkspaceIndexer.build(root: v.root))
    }

    @Test func nameThatIsWrittenInAnotherFormOfTheSameLettersIsTheSameName() throws {
        let v = ScratchWorkspace()
        v.write("A/Caf\u{E9}.md", "Composed.\n")
        v.write("A/Reader.md", "Reads [[Cafe\u{301}]].\n")                  // decomposed: the e and a separate accent
        let before = WorkspaceIndexer.build(root: v.root)
        let result = try NoteRenamer.rename("A/Caf\u{E9}.md", to: "Caf\u{E9} Noir", root: v.root, index: before)
        expectSame(before.moving(["A/Caf\u{E9}.md": result.newID]), WorkspaceIndexer.build(root: v.root))
        let (patched, scanned, _) = try made("Cafe\u{301}", inFolder: "B", text: "Another.\n", in: v)
        expectSame(patched, scanned)
    }

    // MARK: Notes read alone

    private func read(_ ids: [String], in v: ScratchWorkspace, from index: WorkspaceIndex) -> [String: WorkspaceIndexer.NoteReading] {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, WorkspaceIndexer.readNote($0, root: v.root, known: index.notesByID[$0])) })
    }

    @Test func aNoteChangedInPlaceIsWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        v.write("Areas/Health/Running.md", "Now it links to [[Top]] and [[Nowhere]], not to [[Sleep]]. #fitness\n")
        let patched = try #require(before.reconciling(read(["Areas/Health/Running.md"], in: v, from: before)))
        expectSame(patched, WorkspaceIndexer.build(root: v.root))
        #expect(patched.tags.contains { $0.name == "fitness" } && patched.backlinks["Top.md"]?.contains("Areas/Health/Running.md") == true)
    }

    @Test func aNoteMadeAndANoteRemovedByAnotherDeviceAreWhatAScanThenFinds() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        v.write("Areas/Health/Fresh.md", "Fresh. [[Sleep]] #health\n")
        try FileManager.default.removeItem(at: v.root.appendingPathComponent("Archive/Old.md"))
        let ids = ["Areas/Health/Fresh.md", "Archive/Old.md"]
        expectSame(try #require(before.reconciling(read(ids, in: v, from: before))), WorkspaceIndexer.build(root: v.root))
    }

    @Test func aNoteNotOnThisDeviceIsListedWithoutItsText() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        v.write("Areas/Health/.Cloud.md.icloud", "stub")
        let patched = try #require(before.reconciling(read(["Areas/Health/Cloud.md"], in: v, from: before)))
        expectSame(patched, WorkspaceIndexer.build(root: v.root))
        #expect(patched.notesByID["Areas/Health/Cloud.md"]?.contentSkipped == true && patched.texts["Areas/Health/Cloud.md"] == nil)
    }

    @Test func notesThatAreAsTheIndexHasThemAreNothingToShow() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        #expect(before.reconciling(read(["Top.md", "Areas/Plan.md"], in: v, from: before)) == nil)
        #expect(before.reconciling(read(["Never/There.md"], in: v, from: before)) == nil)
    }

    @Test func aSaveThatTheIndexHasSeenIsNothingToShowWhenTheWatcherReportsIt() throws {
        let v = workspace()
        let before = WorkspaceIndexer.build(root: v.root)
        v.write("Top.md", "Rewritten at the top. [[Sleep]] #new\n")
        let seen = try #require(before.reconciling(read(["Top.md"], in: v, from: before)))
        #expect(seen.reconciling(read(["Top.md"], in: v, from: seen)) == nil)
    }
}
