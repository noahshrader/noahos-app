import Testing
import Foundation
@testable import NoahOSCore

/// `WorkspaceSettings`: what both apps show and write of the workspace's settings.
@Suite @MainActor struct WorkspaceSettingsTests {
    /// Waits for `condition`, a main-actor turn at a time.
    private func wait(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() { if Date() > end { return false }; try? await Task.sleep(for: .milliseconds(10)) }
        return true
    }

    private func opened(_ workspace: ScratchWorkspace, copy: WorkspaceState = WorkspaceState(), setsAsideUnreadable: Bool = true) async -> WorkspaceSettings {
        let settings = WorkspaceSettings(setsAsideUnreadable: setsAsideUnreadable)
        settings.open(workspace.root, startingWith: copy)
        _ = await wait { !settings.isLoading }
        return settings
    }

    @Test func aChangeIsShownAtOnceAndWrittenBehindIt() async throws {
        let v = ScratchWorkspace()
        let settings = await opened(v)
        settings.update { $0.togglePin("a.md") }
        #expect(settings.state.pins == ["a.md"])                                  // before anything is written
        settings.flush()
        #expect(await wait { WorkspaceStateFile.onDisk(in: v.root)?.pins == ["a.md"] })
    }

    @Test func theCopyIsShownWhileTheFileIsReadAndTheFileReplacesIt() async throws {
        let v = ScratchWorkspace()
        var inFile = WorkspaceState(); inFile.pins = ["file.md"]
        try WorkspaceStateFile.save(inFile, to: v.root)
        var copy = WorkspaceState(); copy.pins = ["copy.md"]
        let settings = WorkspaceSettings(setsAsideUnreadable: true)
        settings.open(v.root, startingWith: copy)
        #expect(settings.isLoading && settings.state.pins == ["copy.md"])
        #expect(await wait { !settings.isLoading })
        #expect(settings.state.pins == ["file.md"] && settings.canSave)
    }

    @Test func aChangeMadeWhileTheFileIsReadIsMadeAgainOverIt() async throws {
        let v = ScratchWorkspace()
        var inFile = WorkspaceState(); inFile.pins = ["file.md"]
        try WorkspaceStateFile.save(inFile, to: v.root)
        let settings = WorkspaceSettings(setsAsideUnreadable: true)
        settings.open(v.root, startingWith: WorkspaceState())
        settings.update { $0.togglePin("mine.md") }
        #expect(await wait { !settings.isLoading })
        #expect(settings.state.pins == ["file.md", "mine.md"])
        settings.flush()
        #expect(await wait { WorkspaceStateFile.onDisk(in: v.root)?.pins == ["file.md", "mine.md"] })
    }

    @Test func nothingIsWrittenUntilTheFileHasBeenRead() async throws {
        let v = ScratchWorkspace()
        var inFile = WorkspaceState(); inFile.pins = ["file.md"]
        try WorkspaceStateFile.save(inFile, to: v.root)
        var copy = WorkspaceState(); copy.pins = ["copy.md"]
        let settings = await opened(v, copy: copy)
        #expect(settings.state.pins == ["file.md"])
        settings.flush()
        #expect(WorkspaceStateFile.onDisk(in: v.root)?.pins == ["file.md"])           // the copy was not written over it
    }

    @Test func whatAnotherDeviceWroteIsTakenUp() async throws {
        let v = ScratchWorkspace()
        let settings = await opened(v)
        var other = WorkspaceState(); other.pins = ["theirs.md"]
        try WorkspaceStateFile.save(other, to: v.root)
        settings.refresh()
        #expect(await wait { settings.state.pins == ["theirs.md"] })
    }

    @Test func aFileOlderThanAChangeHereIsNotTakenUp() async throws {
        let v = ScratchWorkspace()
        let settings = await opened(v)
        var other = WorkspaceState(); other.pins = ["theirs.md"]
        try WorkspaceStateFile.save(other, to: v.root)
        settings.refresh()
        settings.update { $0.togglePin("mine.md") }                                // made after the read began
        try await Task.sleep(for: .milliseconds(300))
        #expect(settings.state.pins.contains("mine.md"))
        settings.flush()
        #expect(await wait { Set(WorkspaceStateFile.onDisk(in: v.root)?.pins ?? []) == ["theirs.md", "mine.md"] })     // theirs kept, mine added
    }

    @Test func whatAnotherDeviceWroteWhileASaveWasOnItsWayIsKept() async throws {
        let v = ScratchWorkspace()
        let settings = await opened(v)
        settings.update { $0.togglePin("a.md") }
        var other = WorkspaceStateFile.onDisk(in: v.root) ?? WorkspaceState(); other.folderOrder["X"] = ["y"]
        try WorkspaceStateFile.save(other, to: v.root)
        settings.update { $0.togglePin("b.md") }
        settings.flush()
        #expect(await wait { WorkspaceStateFile.onDisk(in: v.root).map { $0.folderOrder["X"] == ["y"] && $0.pins.contains("b.md") } == true })
    }

    @Test func aFileThatIsNotValidIsSetAsideOrLeftAsItIsAndNeverWrittenOver() async throws {
        for aside in [true, false] {
            let v = ScratchWorkspace()
            v.write(".noahos/state.json", "not json")
            let settings = WorkspaceSettings(setsAsideUnreadable: aside)
            var told: [WorkspaceSettings.Trouble] = []
            settings.tell = { told.append($0) }
            settings.open(v.root, startingWith: WorkspaceState())
            #expect(await wait { !settings.isLoading })
            #expect(told.count == 1)
            if aside {
                #expect(settings.canSave)                                             // the old file is kept beside it, and settings start again
                #expect(!v.exists(".noahos/state.json") || v.read(".noahos/state.json") != "not json")
                #expect((try? FileManager.default.contentsOfDirectory(atPath: v.root.appendingPathComponent(".noahos").path))?.contains { $0.hasPrefix("state.unreadable") } == true)
            } else {
                #expect(!settings.canSave)
                settings.update { $0.togglePin("a.md") }
                settings.flush()
                #expect(v.read(".noahos/state.json") == "not json")                   // never replaced
            }
        }
    }

    @Test func reportsAFailedSave() async throws {
        let v = ScratchWorkspace()
        let settings = await opened(v)
        var told: [WorkspaceSettings.Trouble] = []
        settings.tell = { told.append($0) }
        try FileManager.default.removeItem(at: v.root)
        v.write("not a folder", "x")                                                  // the workspace is a file now: nothing can be written in it
        try FileManager.default.removeItem(at: v.root)
        try Data("x".utf8).write(to: v.root)
        settings.update { $0.togglePin("a.md") }
        settings.flush()
        #expect(await wait { !told.isEmpty })
        if case .saveFailed? = told.first {} else { Issue.record("expected a failed save") }
        try? FileManager.default.removeItem(at: v.root)
    }

    @Test func didChangeIsCalledForEveryChangeAndNotForNoChange() async throws {
        let v = ScratchWorkspace()
        let settings = await opened(v)
        var calls = 0
        settings.didChange = { calls += 1 }
        settings.update { $0.togglePin("a.md") }
        settings.update { _ in }
        #expect(calls == 1)
    }
}

/// `NoteOperations`: which notes have file work on the way, in what order it is done, and who waits for it.
@Suite @MainActor struct NoteOperationsTests {
    @Test func aNoteIsBusyFromBeginToEnd() {
        let ops = NoteOperations()
        #expect(!ops.isOperating && !ops.isBusy("a.md"))
        let token = ops.begin(["a.md", "b.md"])
        #expect(ops.isOperating && ops.isBusy("a.md") && ops.isBusy("b.md") && !ops.isBusy("c.md"))
        ops.end(token)
        #expect(!ops.isOperating && !ops.isBusy("a.md"))
    }

    @Test func workIsDoneInTheOrderItWasAskedFor() async {
        let ops = NoteOperations()
        var done: [Int] = []
        let first = ops.queue { try? await Task.sleep(for: .milliseconds(80)); done.append(1) }
        let second = ops.queue { done.append(2) }
        await first.value; await second.value
        #expect(done == [1, 2])
    }

    @Test func settledReturnsWhenTheLastOperationEnds() async {
        let ops = NoteOperations()
        await ops.settled()                                                           // nothing on the way: at once
        let one = ops.begin(["a.md"]), two = ops.begin(["b.md"])
        var returned = false
        let waiter = Task { @MainActor in await ops.settled(); returned = true }
        try? await Task.sleep(for: .milliseconds(30))
        ops.end(one)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!returned)
        ops.end(two)
        await waiter.value
        #expect(returned)
    }

    @Test func settledForANoteWaitsOnlyWhileThatNoteIsBusy() async {
        let ops = NoteOperations()
        let token = ops.begin(["a.md"])
        var returned = false
        let waiter = Task { @MainActor in await ops.settled("a.md"); returned = true }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!returned)
        ops.end(token)
        await waiter.value
        #expect(returned)
        await ops.settled("never.md")                                                 // not busy: at once
    }

    @Test func anOperationOfAWorkspaceThatWasLeftEndsNothingOfTheNewOne() async {
        let ops = NoteOperations()
        let epoch = ops.epoch
        let old = ops.begin(["a.md"])
        ops.reset()
        #expect(!ops.isCurrent(epoch))
        let new = ops.begin(["b.md"])
        var returned = false
        let waiter = Task { @MainActor in await ops.settled(); returned = true }
        try? await Task.sleep(for: .milliseconds(30))
        ops.end(old)                                                                  // the old workspace's file work finishes late
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!returned && ops.isBusy("b.md"))
        ops.end(new)
        await waiter.value
        #expect(returned && ops.isCurrent(ops.epoch))
    }

    @Test func resetReleasesWhatWaitedForTheWorkspaceThatWasLeft() async {
        let ops = NoteOperations()
        _ = ops.begin(["a.md"])
        let waiter = Task { @MainActor in await ops.settled() }
        try? await Task.sleep(for: .milliseconds(30))
        ops.reset()
        await waiter.value
        #expect(!ops.isOperating)
    }
}

/// How the folders are shown while a folder is being moved or renamed.
@Suite struct PendingFolderMoveTests {
    private func tree() -> (WorkspaceIndex, WorkspaceState) {
        var index = WorkspaceIndex.empty
        index.notes = ["A/Sub/one.md", "B/two.md"].map(NoteRecord.stub)
        index = WorkspaceIndexer.listing(of: index.notes, thumbnails: [:])
        return (index, WorkspaceState())
    }

    @Test func aRenameIsShownUnderItsNewNameInItsPlace() {
        let (index, state) = tree()
        let shown = state.orderedFolders(of: index, pending: PendingFolderMove(folder: "A/Sub", parent: "A", name: "Renamed", placement: nil))
        let sub = shown.first { $0.id == "A" }?.children?.first
        #expect(sub?.id == "A/Sub" && sub?.name == "Renamed")
    }

    @Test func aMoveIsShownInItsNewPlace() {
        let (index, state) = tree()
        let shown = state.orderedFolders(of: index, pending: PendingFolderMove(folder: "A/Sub", parent: "B", name: "Sub", placement: nil))
        #expect(shown.paths.contains("B/Sub") && !shown.paths.contains("A/Sub"))
    }

    @Test func noPendingMoveIsTheFoldersAsTheyAre() {
        let (index, state) = tree()
        #expect(state.orderedFolders(of: index, pending: nil).paths == state.ordered(index.folders).paths)
    }
}
