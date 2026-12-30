import Testing
import Foundation
@testable import NoahOSCore

@Suite struct ICloudStubTests {
    @Test func aDownloadThatTimesOutSaysSoInWords() {
        #expect(ICloudFile.DownloadError.timedOut.localizedDescription.hasPrefix("iCloud has not delivered this note yet"))
    }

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
        let workspace = ScratchWorkspace()
        let local = workspace.write("Here.md", "text")
        workspace.write(".Away.md.icloud", "stub")
        #expect(ICloudFile.availability(of: local) == .local)
        #expect(ICloudFile.availability(of: workspace.root.appendingPathComponent("Away.md")) == .notDownloaded)
        #expect(ICloudFile.availability(of: workspace.root.appendingPathComponent("Nowhere.md")) == nil)
    }

    @Test func aPictureThatIsOnlyAStubIsFoundAndNotDownloaded() {
        let workspace = ScratchWorkspace()
        workspace.write("Note.md", "![[away.png]]")
        workspace.write("Attachments/.away.png.icloud", "stub")
        let index = WorkspaceIndexer.build(root: workspace.root)
        let ref = EmbedFinder.find(in: "![[away.png]]").first!
        #expect(EmbedResolver.locate(ref, noteFolder: "", index: index) == .found("Attachments/away.png"))
        #expect(ICloudFile.availability(of: workspace.root.appendingPathComponent("Attachments/away.png")) == .notDownloaded)
    }

    @Test func aDownloadOfALocalFileReturnsAtOnce() async throws {
        let workspace = ScratchWorkspace()
        try await ICloudFile.download(workspace.write("Here.md"), timeout: 1)
    }

    @Test func aDownloadOfAMissingFileFails() async {
        let workspace = ScratchWorkspace()
        await #expect(throws: (any Error).self) { try await ICloudFile.download(workspace.root.appendingPathComponent("Nowhere.md"), timeout: 1) }
    }

    @Test func theIndexListsAStubAsANoteThatIsNotDownloaded() {
        let workspace = ScratchWorkspace()
        workspace.write("Here.md", "#tag")
        workspace.write("Sub/.Away.md.icloud", "stub bytes")
        workspace.write(".Hidden.md.icloud", "")            // at the root: still a note
        workspace.write(".trash/.Gone.md.icloud", "")       // in a hidden folder: not listed
        workspace.write(".Pic.png.icloud", "")              // not a note
        let index = WorkspaceIndexer.build(root: workspace.root)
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
        let workspace = ScratchWorkspace()
        workspace.write("Both.md", "text")
        workspace.write(".Both.md.icloud", "stub")
        let index = WorkspaceIndexer.build(root: workspace.root)
        #expect(index.notes.map(\.id) == ["Both.md"])
        #expect(index.skippedContentCount == 0)
    }
}

@Suite struct ListedPathTests {
    @Test func visibleNotesFoldersAndStubsAreListed() {
        #expect(WorkspaceIndexer.isListed(["Note.md"]))
        #expect(WorkspaceIndexer.isListed(["Projects", "Alpha", "a.md"]))
        #expect(WorkspaceIndexer.isListed(["Projects", ".Alpha.md.icloud"]))
        #expect(WorkspaceIndexer.isListed([]))                       // the workspace folder itself
    }

    @Test func hiddenFilesAndFoldersAreNot() {
        #expect(!WorkspaceIndexer.isListed([".DS_Store"]))
        #expect(!WorkspaceIndexer.isListed([".noahos", "state.json"]))
        #expect(!WorkspaceIndexer.isListed(["Projects", ".git", "HEAD"]))
        #expect(!WorkspaceIndexer.isListed([".trash", ".Gone.md.icloud"]))   // a stub inside a hidden folder is hidden with it
    }

    @Test func aScanOnABackgroundThreadMatchesTheSynchronousOne() async {
        let workspace = ScratchWorkspace()
        workspace.write("A.md", "#one")
        workspace.write("Sub/B.md", "text")
        let scanned = await WorkspaceIndexer.scan(root: workspace.root)
        #expect(scanned.notes.map(\.id).sorted() == WorkspaceIndexer.build(root: workspace.root).notes.map(\.id).sorted())
        #expect(scanned.notes.count == 2)
    }
}

@Suite struct WorkspaceBookmarkTests {
    @Test func aBookmarkOpensTheSameFolderAgain() throws {
        let workspace = ScratchWorkspace()
        let data = try WorkspaceBookmark.make(for: workspace.root)
        let (url, stale) = try WorkspaceBookmark.resolve(data)
        #expect(url.resolvingSymlinksInPath() == workspace.root.resolvingSymlinksInPath())
        #expect(!stale)
    }

    @Test func garbageIsNotABookmark() {
        #expect(throws: (any Error).self) { try WorkspaceBookmark.resolve(Data("not a bookmark".utf8)) }
    }
}

@Suite(.serialized) struct FilePresenterWatcherTests {
    /// Counts reports; waits up to `seconds` for the count to reach `n`.
    final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        private var seen = WorkspaceChanges()
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
        /// Everything reported so far, together.
        var changes: WorkspaceChanges { lock.lock(); defer { lock.unlock() }; return seen }
        func add(_ changes: WorkspaceChanges = WorkspaceChanges()) { lock.lock(); n += 1; seen.formUnion(changes); lock.unlock() }
        /// Waits until what has been reported, together, is something `done` accepts (file presentation also delivers events that were still on their way
        /// from before the watcher was made, so the first report is not always the one that is wanted).
        func wait(until done: (WorkspaceChanges) -> Bool, seconds: Double = 5) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !done(changes), Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
            return done(changes)
        }
        func wait(for n: Int, seconds: Double = 5) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while count < n, Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
            return count >= n
        }
    }

    /// A change made the way iCloud makes it: through file coordination, by a writer that is not the presenter.
    private func coordinatedWrite(_ workspace: ScratchWorkspace, _ path: String, _ text: String) {
        let url = workspace.root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { u in
            try? Data(text.utf8).write(to: u)
        }
    }

    @Test func aCoordinatedEditOfANoteIsReported() async {
        let workspace = ScratchWorkspace()
        workspace.write("A.md", "one")
        workspace.write("Deep/Down/B.md", "one")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: workspace.root, latency: 0.2) { reports.add($0) }
        defer { watcher.stop() }
        coordinatedWrite(workspace, "A.md", "two")
        #expect(await reports.wait(for: 1))
        coordinatedWrite(workspace, "Deep/Down/B.md", "two")
        #expect(await reports.wait(for: 2))
    }

    @Test func aBurstOfChangesIsOneReport() async {
        let workspace = ScratchWorkspace()
        workspace.write("A.md", "0")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: workspace.root, latency: 0.4) { reports.add($0) }
        defer { watcher.stop() }
        for i in 1...5 { coordinatedWrite(workspace, "A.md", "\(i)") }
        #expect(await reports.wait(for: 1))
        try? await Task.sleep(for: .seconds(1))
        #expect(reports.count == 1)
    }

    @Test func hiddenFoldersAreIgnoredAndStubsAreNot() async {
        let workspace = ScratchWorkspace()
        workspace.write(".obsidian/app.json", "{}")
        workspace.write("Keep.md", "x")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: workspace.root, latency: 0.2) { reports.add($0) }
        defer { watcher.stop() }
        coordinatedWrite(workspace, ".obsidian/app.json", "{\"a\":1}")
        try? await Task.sleep(for: .seconds(1))
        #expect(reports.count == 0)
        coordinatedWrite(workspace, ".Keep.md.icloud", "stub")
        #expect(await reports.wait(until: { $0.needsScan }))       // a stub is no note's file: the workspace is scanned for it
    }

    /// What file presentation says is less exact than what FSEvents does (it also says the folder itself changed, which a report takes as a call for a scan),
    /// so the report is only checked for what it names.
    @Test func aReportNamesTheNoteAndTheSettingsThatChanged() async {
        let workspace = ScratchWorkspace()
        workspace.write(".noahos/state.json", "{}")
        workspace.write("Deep/Down/B.md", "one")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: workspace.root, latency: 0.2) { reports.add($0) }
        defer { watcher.stop() }
        coordinatedWrite(workspace, "Deep/Down/B.md", "two")
        #expect(await reports.wait(until: { $0.notes.contains("Deep/Down/B.md") }))
        coordinatedWrite(workspace, ".noahos/state.json", "{\"a\":1}")
        #expect(await reports.wait(until: { $0.settings }))
    }

    @Test func nothingIsReportedAfterStop() async {
        let workspace = ScratchWorkspace()
        workspace.write("A.md", "one")
        let reports = Reports()
        let watcher = FilePresenterWatcher(root: workspace.root, latency: 0.2) { reports.add($0) }
        watcher.stop()
        coordinatedWrite(workspace, "A.md", "two")
        try? await Task.sleep(for: .seconds(1))
        #expect(reports.count == 0)
    }
}

@Suite struct SharedListingTests {
    private func index() -> WorkspaceIndex {
        let workspace = ScratchWorkspace()
        workspace.write("Root.md", "plain #idea")
        workspace.write("A/One.md", "first note about apples")
        workspace.write("A/B/Two.md", "second note #idea")
        return WorkspaceIndexer.build(root: workspace.root)
    }

    @Test func aPlaceHoldsItsOwnNotes() {
        let index = index()
        #expect(Set(index.notes(in: .allNotes).map(\.id)) == ["Root.md", "A/One.md", "A/B/Two.md"])
        #expect(index.notes(in: .folder("A")).map(\.id) == ["A/One.md"])           // not the subfolder's
        #expect(index.notes(in: .folder("")).map(\.id) == ["Root.md"])
        #expect(Set(index.notes(in: .tag("idea")).map(\.id)) == ["Root.md", "A/B/Two.md"])
        #expect(index.notes(in: .tag("none")).isEmpty)
    }

    @Test func foldersKeepTheirOwnSortAndTheRestShareTheDefault() {
        #expect(SidebarItem.folder("A/B").folderPath == "A/B")
        #expect(SidebarItem.allNotes.folderPath == "")
        #expect(SidebarItem.tag("idea").folderPath == "")
    }

    @Test func aPlaceListsItsNotesInItsOwnSortWithThePinsFirst() {
        let workspace = ScratchWorkspace()
        workspace.write("A/Banana.md"); workspace.write("A/Apple.md"); workspace.write("A/Cherry.md"); workspace.write("Root.md")
        let index = WorkspaceIndexer.build(root: workspace.root)
        var state = WorkspaceState()
        state.setSort(.title, forFolder: "A")
        state.pins = ["A/Cherry.md"]
        let titles = NoteListing.groups(in: index, place: .folder("A"), state: state).map { $0.notes.map(\.title) }
        #expect(titles == [["Cherry"], ["Apple", "Banana"]])                       // pinned, then the rest by title
        #expect(NoteListing.groups(in: index, place: nil, state: WorkspaceState()).flatMap(\.notes).count == 4)   // no place: All Notes
    }

    @Test func searchFindsNotesWithTheirSnippets() async {
        let found = await NoteSearch.find("apples", in: index())
        #expect(found.notes.map(\.id) == ["A/One.md"])
        #expect(found.snippets["A/One.md"]?.contains("apples") == true)
        #expect(await NoteSearch.find("   ", in: index()).notes.isEmpty)
    }

    @Test func aReaderLeavesAnUnreadableSettingsFileWhereItIs() throws {
        let workspace = ScratchWorkspace()
        workspace.write(".noahos/state.json", "{ not json")
        let loaded = try WorkspaceStateFile.load(from: workspace.root, setsAsideUnreadable: false)
        #expect(loaded.recovered)
        #expect(loaded.state == WorkspaceState())
        #expect(workspace.read(".noahos/state.json") == "{ not json")                  // not moved aside
        let writer = try WorkspaceStateFile.load(from: workspace.root)                      // the app that owns the file does set it aside
        #expect(writer.recovered)
        #expect(!workspace.exists(".noahos/state.json"))
    }
}
