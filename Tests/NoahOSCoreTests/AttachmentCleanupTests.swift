import Testing
import Foundation
@testable import NoahOSCore

/// What goes with a note when it is deleted and the person has asked for its files to go too: the files only it uses, in the attachments folder.
@Suite struct AttachmentCleanupTests {
    private func only(_ v: ScratchWorkspace, _ id: String) -> [String] { WorkspaceIndexer.build(root: v.root).attachmentsOnlyUsed(by: id) }

    @Test func aFileOnlyThisNoteEmbedsGoes() {
        let v = ScratchWorkspace()
        v.write("A.md", "Text ![[_attachments/one.png]] and ![two](_attachments/two%20x.png) and ![[_attachments/one.png]] again.")
        v.write("B.md", "Nothing here.")
        v.write("_attachments/one.png", "1"); v.write("_attachments/two x.png", "2")
        #expect(only(v, "A.md") == ["_attachments/one.png", "_attachments/two x.png"])      // once each, in the order written
        #expect(only(v, "B.md").isEmpty)
    }

    @Test func aFileAnotherNoteUsesStays() {
        let v = ScratchWorkspace()
        v.write("A.md", "![[_attachments/shared.png]] ![[_attachments/mine.png]] ![[_attachments/linked.pdf]] ![[_attachments/md.png]]")
        v.write("B.md", "![[shared.png]]")                                  // by name
        v.write("Sub/C.md", "See [[_attachments/linked.pdf]]")                // a plain link is a use
        v.write("D.md", "![md](_attachments/md.png)")
        for f in ["shared.png", "mine.png", "linked.pdf", "md.png"] { v.write("_attachments/" + f, "x") }
        #expect(only(v, "A.md") == ["_attachments/mine.png"])
    }

    @Test func onlyTheAttachmentsFolderIsTheAppsToClean() {
        let v = ScratchWorkspace()
        v.write("A.md", "![[kept.png]] ![[_attachments/gone.png]] ![[missing.png]] ![[Other Note]] ![web](https://example.com/x.png)")
        v.write("Pictures/kept.png", "k"); v.write("_attachments/gone.png", "g")
        #expect(only(v, "A.md") == ["_attachments/gone.png"])
    }

    @Test func aNameTwoFilesAnswerToIsNeverGuessed() {
        let v = ScratchWorkspace()
        v.write("A.md", "![[_attachments/same.png]]")
        v.write("B.md", "![[same.png]]")      // which of the two? not known: both are used
        v.write("_attachments/same.png", "1"); v.write("Other/same.png", "2")
        #expect(only(v, "A.md").isEmpty)
    }

    @Test func nothingIsDeletedWhenAnotherNoteWasNotRead() {
        let v = ScratchWorkspace()
        v.write("A.md", "![[_attachments/one.png]]"); v.write("B.md", "text"); v.write("_attachments/one.png", "1")
        var index = WorkspaceIndexer.build(root: v.root)
        #expect(index.attachmentsOnlyUsed(by: "A.md") == ["_attachments/one.png"])
        index.texts["B.md"] = nil      // an iCloud placeholder: it may embed the file
        #expect(index.attachmentsOnlyUsed(by: "A.md").isEmpty)
        #expect(index.attachmentsOnlyUsed(by: "Nowhere.md").isEmpty)
    }

    @Test func aFileThatIsGoneIsReportedNotFatal() {
        let v = ScratchWorkspace()      // the move itself is a note's (`moveToTrash`); a test does not fill the person's Trash
        #expect(WorkspaceOperations.trashFiles(["_attachments/gone.png"], root: v.root) == ["_attachments/gone.png"])
        #expect(WorkspaceOperations.trashFiles([], root: v.root).isEmpty)
    }
}
