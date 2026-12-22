import Testing
import Foundation
@testable import NoahOSCore

/// `VaultSettings`: what both apps show and write of the vault's settings.
@Suite @MainActor struct VaultSettingsTests {
    /// Waits for `condition`, a main-actor turn at a time.
    private func wait(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() { if Date() > end { return false }; try? await Task.sleep(for: .milliseconds(10)) }
        return true
    }

    private func opened(_ vault: ScratchVault, copy: VaultState = VaultState(), setsAsideUnreadable: Bool = true) async -> VaultSettings {
        let settings = VaultSettings(setsAsideUnreadable: setsAsideUnreadable)
        settings.open(vault.root, startingWith: copy)
        _ = await wait { !settings.isLoading }
        return settings
    }

    @Test func aChangeIsShownAtOnceAndWrittenBehindIt() async throws {
        let v = ScratchVault()
        let settings = await opened(v)
        settings.update { $0.togglePin("a.md") }
        #expect(settings.state.pins == ["a.md"])                                  // before anything is written
        settings.flush()
        #expect(await wait { VaultStateFile.onDisk(in: v.root)?.pins == ["a.md"] })
    }

    @Test func theCopyIsShownWhileTheFileIsReadAndTheFileReplacesIt() async throws {
        let v = ScratchVault()
        var inFile = VaultState(); inFile.pins = ["file.md"]
        try VaultStateFile.save(inFile, to: v.root)
        var copy = VaultState(); copy.pins = ["copy.md"]
        let settings = VaultSettings(setsAsideUnreadable: true)
        settings.open(v.root, startingWith: copy)
        #expect(settings.isLoading && settings.state.pins == ["copy.md"])
        #expect(await wait { !settings.isLoading })
        #expect(settings.state.pins == ["file.md"] && settings.canSave)
    }

    @Test func aChangeMadeWhileTheFileIsReadIsMadeAgainOverIt() async throws {
        let v = ScratchVault()
        var inFile = VaultState(); inFile.pins = ["file.md"]
        try VaultStateFile.save(inFile, to: v.root)
        let settings = VaultSettings(setsAsideUnreadable: true)
        settings.open(v.root, startingWith: VaultState())
        settings.update { $0.togglePin("mine.md") }
        #expect(await wait { !settings.isLoading })
        #expect(settings.state.pins == ["file.md", "mine.md"])
        settings.flush()
        #expect(await wait { VaultStateFile.onDisk(in: v.root)?.pins == ["file.md", "mine.md"] })
    }

    @Test func nothingIsWrittenUntilTheFileHasBeenRead() async throws {
        let v = ScratchVault()
        var inFile = VaultState(); inFile.pins = ["file.md"]
        try VaultStateFile.save(inFile, to: v.root)
        var copy = VaultState(); copy.pins = ["copy.md"]
        let settings = await opened(v, copy: copy)
        #expect(settings.state.pins == ["file.md"])
        settings.flush()
        #expect(VaultStateFile.onDisk(in: v.root)?.pins == ["file.md"])           // the copy was not written over it
    }

    @Test func whatAnotherDeviceWroteIsTakenUp() async throws {
        let v = ScratchVault()
        let settings = await opened(v)
        var other = VaultState(); other.pins = ["theirs.md"]
        try VaultStateFile.save(other, to: v.root)
        settings.refresh()
        #expect(await wait { settings.state.pins == ["theirs.md"] })
    }

    @Test func aFileOlderThanAChangeHereIsNotTakenUp() async throws {
        let v = ScratchVault()
        let settings = await opened(v)
        var other = VaultState(); other.pins = ["theirs.md"]
        try VaultStateFile.save(other, to: v.root)
        settings.refresh()
        settings.update { $0.togglePin("mine.md") }                                // made after the read began
        try await Task.sleep(for: .milliseconds(300))
        #expect(settings.state.pins.contains("mine.md"))
        settings.flush()
        #expect(await wait { Set(VaultStateFile.onDisk(in: v.root)?.pins ?? []) == ["theirs.md", "mine.md"] })     // theirs kept, mine added
    }

    @Test func whatAnotherDeviceWroteWhileASaveWasOnItsWayIsKept() async throws {
        let v = ScratchVault()
        let settings = await opened(v)
        settings.update { $0.togglePin("a.md") }
        var other = VaultStateFile.onDisk(in: v.root) ?? VaultState(); other.folderOrder["X"] = ["y"]
        try VaultStateFile.save(other, to: v.root)
        settings.update { $0.togglePin("b.md") }
        settings.flush()
        #expect(await wait { VaultStateFile.onDisk(in: v.root).map { $0.folderOrder["X"] == ["y"] && $0.pins.contains("b.md") } == true })
    }

    @Test func aFileThatIsNotValidIsSetAsideOrLeftAsItIsAndNeverWrittenOver() async throws {
        for aside in [true, false] {
            let v = ScratchVault()
            v.write(".noahos/state.json", "not json")
            let settings = VaultSettings(setsAsideUnreadable: aside)
            var told: [VaultSettings.Trouble] = []
            settings.tell = { told.append($0) }
            settings.open(v.root, startingWith: VaultState())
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
        let v = ScratchVault()
        let settings = await opened(v)
        var told: [VaultSettings.Trouble] = []
        settings.tell = { told.append($0) }
        try FileManager.default.removeItem(at: v.root)
        v.write("not a folder", "x")                                                  // the vault is a file now: nothing can be written in it
        try FileManager.default.removeItem(at: v.root)
        try Data("x".utf8).write(to: v.root)
        settings.update { $0.togglePin("a.md") }
        settings.flush()
        #expect(await wait { !told.isEmpty })
        if case .saveFailed? = told.first {} else { Issue.record("expected a failed save") }
        try? FileManager.default.removeItem(at: v.root)
    }

    @Test func didChangeIsCalledForEveryChangeAndNotForNoChange() async throws {
        let v = ScratchVault()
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

    @Test func anOperationOfAVaultThatWasLeftEndsNothingOfTheNewOne() async {
        let ops = NoteOperations()
        let epoch = ops.epoch
        let old = ops.begin(["a.md"])
        ops.reset()
        #expect(!ops.isCurrent(epoch))
        let new = ops.begin(["b.md"])
        var returned = false
        let waiter = Task { @MainActor in await ops.settled(); returned = true }
        try? await Task.sleep(for: .milliseconds(30))
        ops.end(old)                                                                  // the old vault's file work finishes late
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!returned && ops.isBusy("b.md"))
        ops.end(new)
        await waiter.value
        #expect(returned && ops.isCurrent(ops.epoch))
    }

    @Test func resetReleasesWhatWaitedForTheVaultThatWasLeft() async {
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
    private func tree() -> (VaultIndex, VaultState) {
        var index = VaultIndex.empty
        index.notes = ["A/Sub/one.md", "B/two.md"].map(NoteRecord.stub)
        index = VaultIndexer.listing(of: index.notes, thumbnails: [:])
        return (index, VaultState())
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
