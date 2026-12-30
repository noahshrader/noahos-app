import Testing
import Foundation
@testable import NoahOSCore

@Suite struct WorkspaceChangesTests {
    private func seen(_ paths: [(String, folder: Bool)]) -> WorkspaceChanges {
        var changes = WorkspaceChanges()
        for (path, folder) in paths { changes.add(components: path.split(separator: "/").map(String.init), isFolder: folder) }
        return changes
    }

    @Test func aNotesOwnFileIsReadAlone() {
        #expect(seen([("Areas/Health/Sleep.md", false)]) == WorkspaceChanges(notes: ["Areas/Health/Sleep.md"]))
        #expect(seen([("A.MD", false)]) == WorkspaceChanges(notes: ["A.MD"]))
        #expect(seen([("A.md", false), ("A.md", false), ("B.md", false)]).notes == ["A.md", "B.md"])
    }

    @Test func theSettingsFileIsTheSettings() {
        #expect(seen([(".noahos/state.json", false)]) == WorkspaceChanges(settings: true))
    }

    @Test func aFolderAFileThatIsNotANoteAndAStubNeedTheScan() {
        #expect(seen([("Areas", true)]).needsScan)
        #expect(seen([("Areas/Health/pic.png", false)]).needsScan)
        #expect(seen([("Areas/.Sleep.md.icloud", false)]).needsScan)
        #expect(seen([("Areas/Health", true), ("A.md", false)]) == WorkspaceChanges(notes: ["A.md"], needsScan: true))
    }

    @Test func theWorkspaceItselfNeedsTheScan() {
        #expect(seen([("", true)]).needsScan)
    }

    @Test func whatTheIndexDoesNotListIsNotReported() {
        #expect(seen([(".obsidian/app.json", false), (".git/HEAD", false), (".DS_Store", false), (".noahos/other.json", false), ("Folder/.hidden.md", false)]).isEmpty)
    }

    @Test func fewNotesAreReadAloneAndManyAreScanned() {
        let few = WorkspaceChanges(notes: Set((1...WorkspaceChanges.mostNotesRead).map { "N\($0).md" }))
        #expect(few.readsNotesAlone)
        var many = few
        many.notes.insert("One more.md")
        #expect(!many.readsNotesAlone)
        #expect(!WorkspaceChanges(notes: ["A.md"], needsScan: true).readsNotesAlone)
        #expect(!WorkspaceChanges(settings: true).readsNotesAlone)
    }

    @Test func reportsAreCombined() {
        var all = WorkspaceChanges(notes: ["A.md"])
        all.formUnion(WorkspaceChanges(notes: ["B.md"], settings: true))
        #expect(all == WorkspaceChanges(notes: ["A.md", "B.md"], settings: true))
    }
}
