import Testing
import Foundation
@testable import NoahOSCore

@Suite struct ICloudStubTests {
    @Test func stubNamesRoundTrip() {
        #expect(ICloudFile.stubName(for: "Note.md") == ".Note.md.icloud")
        #expect(ICloudFile.realName(ofStub: ".Note.md.icloud") == "Note.md")
        #expect(ICloudFile.realName(ofStub: ".a.b.md.icloud") == "a.b.md")
    }

    @Test func otherHiddenNamesAreNotStubs() {
        #expect(ICloudFile.realName(ofStub: ".DS_Store") == nil)
        #expect(ICloudFile.realName(ofStub: "Note.md.icloud") == nil)   // not hidden
        #expect(ICloudFile.realName(ofStub: ".icloud") == nil)
        #expect(ICloudFile.realName(ofStub: "..icloud") == nil)
    }

    @Test func availabilityOfALocalFileAndOfAStub() {
        let vault = ScratchVault()
        let local = vault.write("Here.md", "text")
        vault.write(".Away.md.icloud", "stub")
        #expect(ICloudFile.availability(of: local) == .local)
        #expect(ICloudFile.availability(of: vault.root.appendingPathComponent("Away.md")) == .notDownloaded)
        #expect(ICloudFile.availability(of: vault.root.appendingPathComponent("Nowhere.md")) == nil)
    }

    @Test func aDownloadOfALocalFileReturnsAtOnce() async throws {
        let vault = ScratchVault()
        try await ICloudFile.download(vault.write("Here.md"), timeout: 1)
    }

    @Test func aDownloadOfAMissingFileFails() async {
        let vault = ScratchVault()
        await #expect(throws: (any Error).self) { try await ICloudFile.download(vault.root.appendingPathComponent("Nowhere.md"), timeout: 1) }
    }

    @Test func theIndexListsAStubAsANoteThatIsNotDownloaded() {
        let vault = ScratchVault()
        vault.write("Here.md", "#tag")
        vault.write("Sub/.Away.md.icloud", "stub bytes")
        vault.write(".Hidden.md.icloud", "")            // at the root: still a note
        vault.write(".trash/.Gone.md.icloud", "")       // in a hidden folder: not listed
        vault.write(".Pic.png.icloud", "")              // not a note
        let index = VaultIndexer.build(root: vault.root)
        #expect(Set(index.notes.map(\.id)) == ["Here.md", "Sub/Away.md", "Hidden.md"])
        let away = index.notesByID["Sub/Away.md"]
        #expect(away?.title == "Away")
        #expect(away?.folder == "Sub")
        #expect(away?.contentSkipped == true)
        #expect(away?.byteCount == 0)
        #expect(index.skippedContentCount == 2)
        #expect(index.notesByID["Here.md"]?.contentSkipped == false)
        #expect(index.folders.map(\.name) == ["Sub"])
    }

    @Test func aStubBesideItsDownloadedNoteIsListedOnce() {
        let vault = ScratchVault()
        vault.write("Both.md", "text")
        vault.write(".Both.md.icloud", "stub")
        let index = VaultIndexer.build(root: vault.root)
        #expect(index.notes.map(\.id) == ["Both.md"])
        #expect(index.skippedContentCount == 0)
    }
}

@Suite struct ListedPathTests {
    @Test func visibleNotesFoldersAndStubsAreListed() {
        #expect(VaultIndexer.isListed(["Note.md"]))
        #expect(VaultIndexer.isListed(["Projects", "Alpha", "a.md"]))
        #expect(VaultIndexer.isListed(["Projects", ".Alpha.md.icloud"]))
        #expect(VaultIndexer.isListed([]))                       // the vault folder itself
    }

    @Test func hiddenFilesAndFoldersAreNot() {
        #expect(!VaultIndexer.isListed([".DS_Store"]))
        #expect(!VaultIndexer.isListed([".noahos", "state.json"]))
        #expect(!VaultIndexer.isListed(["Projects", ".git", "HEAD"]))
        #expect(!VaultIndexer.isListed([".trash", ".Gone.md.icloud"]))   // a stub inside a hidden folder is hidden with it
    }

    @Test func aScanOnABackgroundThreadMatchesTheSynchronousOne() async {
        let vault = ScratchVault()
        vault.write("A.md", "#one")
        vault.write("Sub/B.md", "text")
        let scanned = await VaultIndexer.scan(root: vault.root)
        #expect(scanned.notes.map(\.id).sorted() == VaultIndexer.build(root: vault.root).notes.map(\.id).sorted())
        #expect(scanned.notes.count == 2)
    }
}

@Suite struct VaultBookmarkTests {
    @Test func aBookmarkOpensTheSameFolderAgain() throws {
        let vault = ScratchVault()
        let data = try VaultBookmark.make(for: vault.root)
        let (url, stale) = try VaultBookmark.resolve(data)
        #expect(url.resolvingSymlinksInPath() == vault.root.resolvingSymlinksInPath())
        #expect(!stale)
    }

    @Test func garbageIsNotABookmark() {
        #expect(throws: (any Error).self) { try VaultBookmark.resolve(Data("not a bookmark".utf8)) }
    }
}

@Suite(.serialized) struct FilePresenterWatcherTests {
    /// Counts reports; waits up to `seconds` for the count to reach `n`.
    final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
        func add() { lock.lock(); n += 1; lock.unlock() }
        func wait(for n: Int, seconds: Double = 5) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while count < n, Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
            return count >= n
        }
    }

    /// A change made the way iCloud makes it: through file coordination, by a writer that is not the presenter.
    private func coordinatedWrite(_ vault: ScratchVault, _ path: String, _ text: String) {
        let url = vault.root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { u in
            try? Data(text.utf8).write(to: u)
        }
    }

    @Test func aCoordinatedEditOfANoteIsReported() async {
        let vault = ScratchVault()
        vault.write("A.md", "one")
        vault.write("Deep/Down/B.md", "one")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: vault.root, latency: 0.2) { reports.add() }
        defer { watcher.stop() }
        coordinatedWrite(vault, "A.md", "two")
        #expect(await reports.wait(for: 1))
        coordinatedWrite(vault, "Deep/Down/B.md", "two")
        #expect(await reports.wait(for: 2))
    }

    @Test func aBurstOfChangesIsOneReport() async {
        let vault = ScratchVault()
        vault.write("A.md", "0")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: vault.root, latency: 0.4) { reports.add() }
        defer { watcher.stop() }
        for i in 1...5 { coordinatedWrite(vault, "A.md", "\(i)") }
        #expect(await reports.wait(for: 1))
        try? await Task.sleep(for: .seconds(1))
        #expect(reports.count == 1)
    }

    @Test func hiddenFoldersAreIgnoredAndStubsAreNot() async {
        let vault = ScratchVault()
        vault.write(".noahos/state.json", "{}")
        vault.write("Keep.md", "x")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: vault.root, latency: 0.2) { reports.add() }
        defer { watcher.stop() }
        coordinatedWrite(vault, ".noahos/state.json", "{\"a\":1}")
        try? await Task.sleep(for: .seconds(1))
        #expect(reports.count == 0)
        coordinatedWrite(vault, ".Keep.md.icloud", "stub")
        #expect(await reports.wait(for: 1))
    }

    @Test func nothingIsReportedAfterStop() async {
        let vault = ScratchVault()
        vault.write("A.md", "one")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: vault.root, latency: 0.2) { reports.add() }
        watcher.stop()
        coordinatedWrite(vault, "A.md", "two")
        try? await Task.sleep(for: .seconds(1))
        #expect(reports.count == 0)
    }
}
