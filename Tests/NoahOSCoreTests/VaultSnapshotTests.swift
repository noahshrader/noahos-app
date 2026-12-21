import Testing
import Foundation
@testable import NoahOSCore

@Suite struct VaultSnapshotTests {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("snapshots-\(UUID().uuidString)") }

    private func vault() -> ScratchVault {
        let v = ScratchVault()
        v.write("Top.md", "# Top\n#idea and [[Deep Note]]")
        v.write("Projects/Plan.md", "Plan #work #idea")
        v.write("Projects/Alpha/Deep Note.md", "Deep #work")
        v.write("Projects/Alpha/pic.png", "x")
        return v
    }

    @Test func aSnapshotHasWhatTheListsShowAndNothingElse() {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let scanned = VaultIndexer.build(root: v.root)
        VaultSnapshot.save(scanned, for: v.root, in: directory)
        VaultSnapshot.flush()
        let loaded = VaultSnapshot.load(for: v.root, in: directory)
        #expect(loaded?.notes == scanned.notes && loaded?.notesByID == scanned.notesByID)
        #expect(loaded?.folders == scanned.folders && loaded?.tags == scanned.tags)
        #expect(loaded?.noteIDsByPathKey == scanned.noteIDsByPathKey && loaded?.noteIDsByName == scanned.noteIDsByName)
        #expect(loaded?.texts.isEmpty == true && loaded?.links.isEmpty == true && loaded?.attachmentPaths.isEmpty == true)
    }

    @Test func aListingIsWhatAScanMakesOfTheSameNotes() {
        let v = vault()
        let scanned = VaultIndexer.build(root: v.root)
        let listed = VaultIndexer.listing(of: scanned.notes)
        #expect(listed.notes == scanned.notes && listed.folders == scanned.folders && listed.tags == scanned.tags)
        #expect(listed.folders.map(\.name) == ["Projects"] && listed.folders.first?.count == 2)
    }

    @Test func eachVaultHasItsOwnSnapshot() {
        let a = vault(), b = ScratchVault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        b.write("Only.md", "x")
        VaultSnapshot.save(VaultIndexer.build(root: a.root), for: a.root, in: directory)
        VaultSnapshot.save(VaultIndexer.build(root: b.root), for: b.root, in: directory)
        VaultSnapshot.flush()
        #expect(VaultSnapshot.load(for: a.root, in: directory)?.notes.count == 3)
        #expect(VaultSnapshot.load(for: b.root, in: directory)?.notes.map(\.id) == ["Only.md"])
        #expect(VaultSnapshot.load(for: ScratchVault().root, in: directory) == nil)
    }

    @Test func theSettingsAreKeptForTheNextLaunchTooAndEachVaultHasItsOwn() {
        let a = vault(), b = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(VaultSnapshot.loadSettings(for: a.root, in: directory) == nil)
        var settings = VaultState()
        settings.dailyNote.enabled = true
        settings.inbox.enabled = true
        VaultSnapshot.saveSettings(settings, for: a.root, in: directory)
        VaultSnapshot.flush()
        #expect(VaultSnapshot.loadSettings(for: a.root, in: directory) == settings)
        #expect(VaultSnapshot.loadSettings(for: b.root, in: directory) == nil)
        VaultSnapshot.save(VaultIndexer.build(root: a.root), for: a.root, in: directory)      // the notes are in a file of their own
        VaultSnapshot.flush()
        #expect(VaultSnapshot.loadSettings(for: a.root, in: directory) == settings && VaultSnapshot.load(for: a.root, in: directory)?.notes.count == 3)
    }

    @Test func aSnapshotThatCannotBeUsedIsAsIfThereWasNone() throws {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        VaultSnapshot.save(VaultIndexer.build(root: v.root), for: v.root, in: directory)
        VaultSnapshot.flush()
        let file = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("not json".utf8).write(to: file)
        #expect(VaultSnapshot.load(for: v.root, in: directory) == nil)
        try Data(#"{"version":99,"notes":[]}"#.utf8).write(to: file)
        #expect(VaultSnapshot.load(for: v.root, in: directory) == nil)
    }

    @Test func aSnapshotKnowsWhichPictureEachNoteShows() {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        v.write("Projects/Alpha/Photo Note.md", "![[pic.png]]\ntext")
        let scanned = VaultIndexer.build(root: v.root)
        let id = "Projects/Alpha/Photo Note.md"
        #expect(scanned.thumbnails == [id: "Projects/Alpha/pic.png"])
        VaultSnapshot.save(scanned, for: v.root, in: directory)
        VaultSnapshot.flush()
        let loaded = VaultSnapshot.load(for: v.root, in: directory)
        #expect(loaded?.thumbnailAttachment(for: id) == "Projects/Alpha/pic.png")
        #expect(loaded?.thumbnails == scanned.thumbnails)
        #expect(loaded?.thumbnailAttachment(for: "Top.md") == nil)
    }

    private func modified(_ file: URL) throws -> Date? { try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date }

    @Test func aSnapshotIsNotWrittenAgainWhenNothingChanged() throws {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let scanned = VaultIndexer.build(root: v.root)
        VaultSnapshot.save(scanned, for: v.root, in: directory); VaultSnapshot.flush()
        let file = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: file.path)
        let shown = try #require(VaultSnapshot.load(for: v.root, in: directory))
        VaultSnapshot.save(scanned, unlessSameAs: shown, for: v.root, in: directory); VaultSnapshot.flush()
        #expect(shown.notes == scanned.notes && shown.thumbnails == scanned.thumbnails)
        #expect(try modified(file) == Date(timeIntervalSince1970: 1000))
        // a note that gained a picture is a change
        v.write("Top.md", "# Top\n![[pic.png]]")
        VaultSnapshot.save(VaultIndexer.build(root: v.root), unlessSameAs: shown, for: v.root, in: directory); VaultSnapshot.flush()
        #expect(try modified(file) != Date(timeIntervalSince1970: 1000))
    }

    // MARK: The keeper

    @Test func changesAskedForInQuickSuccessionAreWrittenOnceWhenTheyStop() async {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let keeper = SnapshotKeeper(directory: directory, quiet: 0.3)
        let first = VaultIndexer.build(root: v.root)
        v.write("Top.md", "# Top\nchanged #idea and [[Deep Note]]")
        v.write("Late.md", "Late")
        let last = VaultIndexer.build(root: v.root)
        keeper.keep(first, for: v.root)
        keeper.keep(last, for: v.root)
        VaultSnapshot.flush()
        #expect(VaultSnapshot.load(for: v.root, in: directory) == nil)          // not yet: the quiet period has not passed
        try? await Task.sleep(for: .seconds(0.8))
        VaultSnapshot.flush()
        #expect(VaultSnapshot.load(for: v.root, in: directory)?.notes == last.notes)
    }

    @Test func aFlushWritesWhatWaitsAtOnce() {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let keeper = SnapshotKeeper(directory: directory, quiet: 60)
        let scanned = VaultIndexer.build(root: v.root)
        keeper.keep(scanned, for: v.root)
        keeper.flush()
        #expect(VaultSnapshot.load(for: v.root, in: directory)?.notes == scanned.notes)
    }

    @Test func whatTheSnapshotHoldsAlreadyIsNotWrittenAgain() throws {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let scanned = VaultIndexer.build(root: v.root)
        VaultSnapshot.save(scanned, for: v.root, in: directory); VaultSnapshot.flush()
        let file = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: file.path)
        let keeper = SnapshotKeeper(directory: directory, quiet: 60)
        keeper.keep(scanned, unlessSameAs: scanned, for: v.root)       // what the lists showed from the snapshot, and the scan agrees
        keeper.flush()
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == Date(timeIntervalSince1970: 1000))
    }

    @Test func theSettingsAreKeptWithTheNotesAndOnlyWhenTheyDifferFromWhatWasShown() throws {
        let v = vault(), directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let keeper = SnapshotKeeper(directory: directory, quiet: 60)
        var settings = VaultState(); settings.pins = ["Top.md"]
        keeper.keep(settings, unlessSameAs: VaultState(), for: v.root)
        #expect(VaultSnapshot.loadSettings(for: v.root, in: directory) == nil)         // on the quiet timer, like the notes
        keeper.flush()
        #expect(VaultSnapshot.loadSettings(for: v.root, in: directory)?.pins == ["Top.md"])

        let file = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: file.path)
        keeper.keep(settings, unlessSameAs: settings, for: v.root)                    // what was shown from the copy, and the file agrees
        keeper.flush()
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date == Date(timeIntervalSince1970: 1000))
    }
}
