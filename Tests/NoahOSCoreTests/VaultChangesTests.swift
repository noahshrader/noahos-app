import Testing
import Foundation
@testable import NoahOSCore

@Suite struct VaultChangesTests {
    private func seen(_ paths: [(String, folder: Bool)]) -> VaultChanges {
        var changes = VaultChanges()
        for (path, folder) in paths { changes.add(components: path.split(separator: "/").map(String.init), isFolder: folder) }
        return changes
    }

    @Test func aNotesOwnFileIsReadAlone() {
        #expect(seen([("Areas/Health/Sleep.md", false)]) == VaultChanges(notes: ["Areas/Health/Sleep.md"]))
        #expect(seen([("A.MD", false)]) == VaultChanges(notes: ["A.MD"]))
        #expect(seen([("A.md", false), ("A.md", false), ("B.md", false)]).notes == ["A.md", "B.md"])
    }

    @Test func theSettingsFileIsTheSettings() {
        #expect(seen([(".noahos/state.json", false)]) == VaultChanges(settings: true))
    }

    @Test func aFolderAFileThatIsNotANoteAndAStubNeedTheScan() {
        #expect(seen([("Areas", true)]).needsScan)
        #expect(seen([("Areas/Health/pic.png", false)]).needsScan)
        #expect(seen([("Areas/.Sleep.md.icloud", false)]).needsScan)
        #expect(seen([("Areas/Health", true), ("A.md", false)]) == VaultChanges(notes: ["A.md"], needsScan: true))
    }

    @Test func theVaultItselfNeedsTheScan() {
        #expect(seen([("", true)]).needsScan)
    }

    @Test func whatTheIndexDoesNotListIsNotReported() {
        #expect(seen([(".obsidian/app.json", false), (".git/HEAD", false), (".DS_Store", false), (".noahos/other.json", false), ("Folder/.hidden.md", false)]).isEmpty)
    }

    @Test func fewNotesAreReadAloneAndManyAreScanned() {
        let few = VaultChanges(notes: Set((1...VaultChanges.mostNotesRead).map { "N\($0).md" }))
        #expect(few.readsNotesAlone)
        var many = few
        many.notes.insert("One more.md")
        #expect(!many.readsNotesAlone)
        #expect(!VaultChanges(notes: ["A.md"], needsScan: true).readsNotesAlone)
        #expect(!VaultChanges(settings: true).readsNotesAlone)
    }

    @Test func reportsAreCombined() {
        var all = VaultChanges(notes: ["A.md"])
        all.formUnion(VaultChanges(notes: ["B.md"], settings: true))
        #expect(all == VaultChanges(notes: ["A.md", "B.md"], settings: true))
    }
}
