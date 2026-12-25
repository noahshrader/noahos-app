import Testing
import Foundation
@testable import NoahOSCore

private func eventually(_ seconds: Double = 5, _ done: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
    return done()
}

/// An open note's life on disk (invented notes in a temporary folder). The "buffer" stands for the text view's own string.
@MainActor @Suite struct NoteFileSessionTests {
    @MainActor private final class Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("session-\(UUID().uuidString)")
        let url: URL
        private(set) var buffer = ""
        private(set) var told: [String] = []
        let session: NoteFileSession

        init(_ text: String) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            url = folder.appendingPathComponent("Note.md")
            try Data(text.utf8).write(to: url)
            let box = Box()
            session = NoteFileSession(url: url, permissionMessage: "no permission") { [box] in box.told.append($0) }
            self.box = box
            session.liveText = { [box] in box.buffer }
        }
        private let box: Box
        private final class Box { var buffer = ""; var told: [String] = [] }

        var disk: String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        var messages: [String] { box.told }
        deinit { try? FileManager.default.removeItem(at: folder) }

        func open() async {
            session.load()
            _ = await eventually { session.status != .loading }
            box.buffer = session.text
        }
        /// Opens with what the index holds of the note: shown before anything is read.
        func open(seededWith known: String) async {
            session.load(seededWith: known)
            box.buffer = session.text
            _ = await eventually { !session.isSeeded }
        }
        func type(_ text: String) { box.buffer = text; session.textDidChange() }
        /// What the text view does when the session loads text again.
        func show() { box.buffer = session.text }
        func changeOnDisk(_ text: String) throws { try Data(text.utf8).write(to: url) }
    }

    // MARK: Opened from the index

    @Test func aNoteOpenedWithTheIndexsTextIsShownBeforeTheFileIsRead() async throws {
        let f = try Fixture("Hello\n")
        f.session.load(seededWith: "Hello\n")
        #expect(f.session.status == .ready && f.session.text == "Hello\n" && f.session.loadCount == 1 && f.session.isSeeded)
    }

    @Test func aFileThatIsWhatWasShownChangesNothing() async throws {
        let f = try Fixture("Hello\n")
        await f.open(seededWith: "Hello\n")
        #expect(f.session.loadCount == 1 && f.session.status == .ready && !f.session.changedOnDisk)      // the view is not told to show the text again
        f.type("Hello there\n")
        await f.session.save()
        #expect(f.disk == "Hello there\n")                       // and what was shown can be saved over the file
    }

    @Test func aFileThatIsNotWhatWasShownReplacesItWhenNothingWasTyped() async throws {
        let f = try Fixture("Newer\n")
        await f.open(seededWith: "Older\n")
        #expect(await eventually { f.session.text == "Newer\n" && f.session.loadCount == 2 })
        #expect(!f.session.changedOnDisk)
    }

    @Test func editsTypedOnTheSeededTextAreMergedWithAFileThatIsNotWhatWasShown() async throws {
        let f = try Fixture("one\ntwo\nthree\nfour\n")
        f.session.load(seededWith: "one\ntwo\nthree\n")           // the index was behind: the file has a line more
        f.show()
        f.type("ONE\ntwo\nthree\n")
        #expect(await eventually { f.session.changedOnDisk })     // the read did not replace what was typed
        await f.session.save()
        #expect(f.disk == "ONE\ntwo\nthree\nfour\n")              // saved by the rules for a file that changed under edits
    }

    @Test func textThatCannotBeEditedAsItIsIsNotShownBeforeTheRead() async throws {
        let f = try Fixture("a\r\nb\r\n")
        f.session.load(seededWith: "a\r\nb\r\n")
        #expect(f.session.status == .loading && !f.session.isSeeded)
        _ = await eventually { f.session.status != .loading }
        #expect(f.session.status != .ready)
    }

    @Test func theBaseTextIsWhatTheNoteWasWhenLastLoadedSavedOrOverwritten() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        #expect(f.session.baseText == "Hello\n")
        f.type("Hello there\n")
        #expect(f.session.baseText == "Hello\n")                // typing does not move it
        await f.session.save()
        #expect(f.session.baseText == "Hello there\n")
        f.type("Mine\n")
        try f.changeOnDisk("Theirs\n")
        await f.session.save()
        #expect(f.session.baseText == "Hello there\n")          // a refused save does not either
        await f.session.keepMine(overwriting: Data("Theirs\n".utf8))
        #expect(f.session.baseText == "Mine\n")                 // the save that follows is of the text typed
    }

    @Test func whileTheFileMovesEditsStayInTheBufferAndAreSavedWhereTheFileIsOnceItHasMoved() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Hello there\n")
        f.session.hold()
        await f.session.save()                                    // a save of its own accord waits: the file is about to move
        #expect(f.disk == "Hello\n" && f.session.isDirty)
        await f.session.saveBeforeMove()                          // what is typed is written first, where the file still is
        #expect(f.disk == "Hello there\n" && !f.session.isDirty)
        f.type("Hello there, again\n")                           // typed while it moves
        let moved = f.folder.appendingPathComponent("Renamed.md")
        try FileManager.default.moveItem(at: f.url, to: moved)
        await f.session.diskMayHaveChanged()                      // not looked at: the file is not where it was, and that is not a deletion
        #expect(f.session.conflict == nil)
        f.session.release(at: moved)
        #expect(f.session.url == moved && !f.session.isHeld)
        #expect(await eventually { (try? String(contentsOf: moved, encoding: .utf8)) == "Hello there, again\n" })   // autosave, to the new place
        #expect(f.session.conflict == nil)
    }

    @Test func editsLeftWhenABufferIsLetGoOfWhileTheFileMovesAreWrittenBeforeItMoves() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Typed, then the note was switched away from\n")
        f.session.hold()
        f.session.close()                                         // the editor is let go of while the file is on its way
        #expect(f.disk == "Hello\n")
        await f.session.saveBeforeMove()
        #expect(f.disk == "Typed, then the note was switched away from\n" && f.messages.isEmpty)
    }

    @Test func aTrashedNoteLetsGoOfItsBufferAndWritesNothing() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Typed\n")
        f.session.hold()
        f.session.discard()
        await f.session.saveBeforeMove()
        #expect(f.disk == "Hello\n" && !f.session.isDirty)
    }

    @Test func aReleaseWithoutAMoveLeavesTheFileWhereItWas() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.session.hold()
        f.type("Typed\n")
        f.session.release()                                       // the move was refused
        #expect(f.session.url == f.url)
        #expect(await eventually { f.disk == "Typed\n" })
    }

    @Test func aNoteIsLoadedAndNotDirty() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        #expect(f.session.status == .ready && f.session.text == "Hello\n" && !f.session.isDirty && f.session.loadCount == 1)
    }

    @Test func anEditIsSavedByTheSessionAndNothingElse() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Hello there\n")
        #expect(f.session.isDirty && f.disk == "Hello\n")
        await f.session.save()
        #expect(!f.session.isDirty && f.disk == "Hello there\n")
    }

    @Test func saveWaitsForNoOneButLeavesAnUneditedNoteAlone() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        await f.session.save()
        #expect(f.disk == "Hello\n" && !f.session.isDirty)
    }

    @Test func aFileChangedUnderUnsavedEditsIsAConflictAndNothingIsOverwritten() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Mine\n")
        try f.changeOnDisk("Theirs\n")
        await f.session.save()
        #expect(f.session.conflict == .changedOnDisk(Data("Theirs\n".utf8)) && f.disk == "Theirs\n")
        await f.session.keepMine(overwriting: Data("Theirs\n".utf8))
        #expect(f.session.conflict == nil && f.disk == "Mine\n" && !f.session.isDirty)
    }

    @Test func aCleanNoteIsReadAgainWhenTheFileChanges() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        try f.changeOnDisk("Changed elsewhere\n")
        await f.session.diskMayHaveChanged()
        #expect(f.session.text == "Changed elsewhere\n" && f.session.loadCount == 2 && f.session.keepsPositionOnLoad)
    }

    @Test func aNoteWithUnsavedEditsIsNeverReplacedByTheFilesChange() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Mine\n")
        try f.changeOnDisk("Theirs\n")
        await f.session.diskMayHaveChanged()
        #expect(f.session.changedOnDisk && f.session.loadCount == 1)
    }

    @Test func aChangeToOtherLinesUnderUnsavedEditsIsMergedAndSaved() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A\nB mine\nC\n")
        try f.changeOnDisk("A\nB\nC\nD\n")
        await f.session.diskMayHaveChanged()
        #expect(!f.session.changedOnDisk && f.session.conflict == nil)
        #expect(f.session.loadCount == 2 && f.session.keepsPositionOnLoad && f.session.text == "A\nB mine\nC\nD\n")
        #expect(f.disk == "A\nB mine\nC\nD\n" && !f.session.isDirty && f.session.baseText == f.disk)      // both sides' changes, saved
        #expect(f.messages.count == 1)
        f.show()
        f.type("A\nB mine\nC\nD\nmore\n")                     // and the note goes on from there
        await f.session.save()
        #expect(f.disk == "A\nB mine\nC\nD\nmore\n" && f.session.conflict == nil)
    }

    @Test func theCaretFollowsTheLinesThatMovedAboveIt() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A\nB\nC mine\n")
        try f.changeOnDisk("Z\nA\nB\nC\n")
        await f.session.diskMayHaveChanged()
        #expect(f.session.text == "Z\nA\nB\nC mine\n")
        #expect(f.session.position(afterLoad: 4) == 6 && f.session.position(afterLoad: 0) == 2)      // the start of "C", of "A"
    }

    @Test func aSaveRefusedBecauseTheFileChangedElsewhereMergesAndSaves() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A!\nB\nC\n")
        try f.changeOnDisk("A\nB\nC!\n")                 // nobody told the session
        await f.session.save()
        #expect(f.session.conflict == nil && f.disk == "A!\nB\nC!\n" && !f.session.isDirty && f.messages.count == 1)
        #expect(f.session.text == "A!\nB\nC!\n")
    }

    @Test func changesToTheSameLinesAreStillTheirOwnConflict() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A!\nB\nC\n")
        try f.changeOnDisk("A?\nB\nC\n")
        await f.session.diskMayHaveChanged()
        #expect(f.session.changedOnDisk && f.session.loadCount == 1 && f.messages.isEmpty)
        await f.session.save()
        #expect(f.session.conflict == .changedOnDisk(Data("A?\nB\nC\n".utf8)) && f.disk == "A?\nB\nC\n")
    }

    @Test func aFileThatIsNoLongerPlainTextIsNotMerged() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A!\nB\nC\n")
        try f.changeOnDisk("A\r\nB\r\nC!\r\n")        // line endings the app does not edit
        await f.session.save()
        #expect(f.session.conflict != nil && f.messages.isEmpty)
    }

    @Test func whatWasTypedJustBeforeTheMergeIsInIt() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A!\nB\nC\n")
        try f.changeOnDisk("A\nB\nC!\n")
        f.type("A!!\nB\nC\n")
        await f.session.diskMayHaveChanged()
        #expect(f.disk == "A!!\nB\nC!\n" && f.session.text == "A!!\nB\nC!\n")
    }

    @Test func textTypedWhileAMergeIsWrittenIsKeptAndSavedWithIt() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A!\nB\nC\n")
        try f.changeOnDisk("A\nB\nC!\n")
        // the person types as the merged file lands on disk: the buffer is what was typed, which does not have what changed on disk
        var typed = false
        f.session.liveText = { [f] in
            if f.disk == "A!\nB\nC!\n" { typed = true }
            return typed ? "A!!\nB\nC\n" : "A!\nB\nC\n"
        }
        await f.session.diskMayHaveChanged()
        #expect(f.disk == "A!!\nB\nC!\n" && !f.session.isDirty && f.session.conflict == nil)      // what was typed is in the file, with both sides' changes
        #expect(f.session.text == "A!!\nB\nC!\n" && f.session.baseText == f.disk)
    }

    @Test func editsLeftByASecondCloseWhileTheFileMovesAreNotLost() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Typed\n")
        f.session.hold()
        f.session.close()
        f.session.close()                                          // the screen is let go of again (nothing is unsaved now: it was taken the first time)
        await f.session.saveBeforeMove()
        #expect(f.disk == "Typed\n")
    }

    @Test func editsLeftAfterTheWriteBeforeTheMoveAreWrittenWhenTheFileIsReleased() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.session.hold()
        f.type("Typed before\n")
        await f.session.saveBeforeMove()
        f.type("Typed before, and after\n")                       // typed after the file was written for the move, and the screen is let go of before it has moved
        f.session.close()
        f.session.release()
        #expect(await eventually { f.disk == "Typed before, and after\n" })
    }

    @Test func aDeletedNoteKeepsTheEditsAndOffersACopy() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Mine\n")
        try FileManager.default.removeItem(at: f.url)
        await f.session.diskMayHaveChanged()
        #expect(f.session.conflict == .deletedOnDisk)
        await f.session.saveMineAsCopy()
        #expect(FileManager.default.fileExists(atPath: f.folder.appendingPathComponent("Note (my edits).md").path))
    }

    @Test func aFileThatCannotBeReadRightNowIsNotADeletion() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Mine\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: f.url.path)      // there, and refused (as a download in progress or a moment's refusal is)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: f.url.path) }
        await f.session.diskMayHaveChanged()
        #expect(f.session.conflict == nil && f.session.isDirty)
    }

    @Test func leavingWritesUnsavedEditsOrKeepsACopy() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Mine\n")
        f.session.flush()
        #expect(f.disk == "Mine\n" && f.messages.isEmpty)
        f.type("Mine again\n")
        try f.changeOnDisk("Theirs\n")
        f.session.flush()
        #expect(f.disk == "Theirs\n" && f.messages.count == 1)
        #expect(FileManager.default.fileExists(atPath: f.folder.appendingPathComponent("Note (my edits).md").path))
    }

    @Test func leavingMergesWhatChangedElsewhereInsteadOfMakingACopy() async throws {
        let f = try Fixture("A\nB\nC\n")
        await f.open()
        f.type("A!\nB\nC\n")
        try f.changeOnDisk("A\nB\nC!\n")
        f.session.flush()
        #expect(f.disk == "A!\nB\nC!\n" && f.messages.count == 1 && f.messages[0].contains("merged"))
        #expect(!FileManager.default.fileExists(atPath: f.folder.appendingPathComponent("Note (my edits).md").path))
    }

    @Test func aClosedSessionCannotReadOrWriteTheBuffer() async throws {
        let f = try Fixture("Hello\n")
        await f.open()
        f.type("Mine\n")
        f.session.close()
        _ = await eventually { f.disk == "Mine\n" }
        f.type("Later\n")
        await f.session.save()
        #expect(f.disk == "Mine\n")
    }

    @Test func twoReportsOfTheSameChangeReloadTheNoteOnce() async throws {
        let f = try Fixture("One\n")
        await f.open()
        let loads = f.session.loadCount
        try f.changeOnDisk("Two\n")
        async let first: Void = f.session.diskMayHaveChanged()
        async let second: Void = f.session.diskMayHaveChanged()
        _ = await (first, second)
        #expect(f.session.text == "Two\n" && f.session.loadCount == loads + 1)
    }

    // MARK: Versions iCloud kept

    /// What iCloud would report for the note: versions waiting for a choice, and what was done with them.
    private final class Versions: NoteVersionStore, @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [ConflictingVersion]
        private var settled: [ConflictingVersion] = []
        init(_ texts: [String]) { waiting = texts.map { ConflictingVersion(data: Data($0.utf8), modified: nil, device: "Phone") } }
        func conflictingVersions(of url: URL) -> [ConflictingVersion] { lock.withLock { waiting } }
        func resolve(_ version: ConflictingVersion, of url: URL) { lock.withLock { waiting.removeAll { $0 == version }; settled.append(version) } }
        var resolved: [String] { lock.withLock { settled.map { String(decoding: $0.data, as: UTF8.self) } } }
        var left: Int { lock.withLock { waiting.count } }
    }

    private func open(_ text: String, otherVersions: [String]) async throws -> (Fixture, Versions) {
        let f = try Fixture(text)
        let versions = Versions(otherVersions)
        f.session.versions = versions
        await f.open()
        return (f, versions)
    }

    /// The version the session offers: it is offered a moment after the note is shown (the check for versions runs off the main thread), so this waits for it.
    private func otherVersion(of f: Fixture) async throws -> ConflictingVersion {
        _ = await eventually { if case .otherVersion? = f.session.conflict { true } else { false } }
        guard case .otherVersion(let other)? = f.session.conflict else { throw CocoaError(.fileReadUnknown) }
        return other
    }

    @Test func aVersionThatDiffersIsOfferedWhenTheNoteOpens() async throws {
        let (f, versions) = try await open("Mine\n", otherVersions: ["Theirs\n"])
        #expect(String(decoding: try await otherVersion(of: f).data, as: UTF8.self) == "Theirs\n")
        #expect(f.disk == "Mine\n" && versions.left == 1)          // nothing is decided, or written, before the person chooses
    }

    @Test func aVersionWithTheNotesOwnBytesIsSettledWithoutAsking() async throws {
        let (f, versions) = try await open("Same\n", otherVersions: ["Same\n"])
        #expect(f.session.conflict == nil && versions.left == 0)
    }

    @Test func nothingIsOfferedWhileThereAreUnsavedEdits() async throws {
        let (f, _) = try await open("Mine\n", otherVersions: [])
        f.type("Mine, edited\n")
        let versions = Versions(["Theirs\n"])
        f.session.versions = versions
        await f.session.diskMayHaveChanged()
        #expect(f.session.conflict == nil)
    }

    @Test func keepingThisVersionLeavesTheNoteAndLetsTheOtherGo() async throws {
        let (f, versions) = try await open("Mine\n", otherVersions: ["Theirs\n"])
        await f.session.keepThisVersion(over: try await otherVersion(of: f))
        #expect(f.disk == "Mine\n" && f.session.conflict == nil)
        #expect(versions.resolved == ["Theirs\n"] && versions.left == 0)
    }

    @Test func usingTheOtherVersionReplacesTheNoteAndShowsIt() async throws {
        let (f, versions) = try await open("Mine\n", otherVersions: ["Theirs\n"])
        await f.session.useOtherVersion(try await otherVersion(of: f))
        #expect(f.disk == "Theirs\n" && f.session.text == "Theirs\n" && f.session.conflict == nil)
        #expect(f.session.baseText == "Theirs\n" && versions.left == 0)     // it now is the note, so it is settled
    }

    @Test func usingTheOtherVersionIsRefusedIfTheNoteChangedSinceItWasShown() async throws {
        let (f, versions) = try await open("Mine\n", otherVersions: ["Theirs\n"])
        let other = try await otherVersion(of: f)
        try f.changeOnDisk("Changed again\n")
        await f.session.useOtherVersion(other)
        #expect(f.disk == "Changed again\n")                       // not overwritten
        #expect(f.session.errorMessage != nil && versions.left == 1)
    }

    @Test func keepingBothSavesTheOtherBesideTheNote() async throws {
        let (f, versions) = try await open("Mine\n", otherVersions: ["Theirs\n"])
        await f.session.keepBoth(with: try await otherVersion(of: f))
        let copy = f.folder.appendingPathComponent("Note (conflicted copy).md")
        #expect(try String(contentsOf: copy, encoding: .utf8) == "Theirs\n" && f.disk == "Mine\n")
        #expect(versions.left == 0 && f.messages.contains { $0.contains("conflicted copy") })
    }

    @Test func severalVersionsAreOfferedOneAfterTheOther() async throws {
        let (f, versions) = try await open("Mine\n", otherVersions: ["First\n", "Second\n"])
        #expect(String(decoding: try await otherVersion(of: f).data, as: UTF8.self) == "First\n")
        await f.session.keepThisVersion(over: try await otherVersion(of: f))
        #expect(String(decoding: try await otherVersion(of: f).data, as: UTF8.self) == "Second\n")
        await f.session.keepThisVersion(over: try await otherVersion(of: f))
        #expect(f.session.conflict == nil && versions.resolved == ["First\n", "Second\n"])
    }

    @Test func aVersionThatCannotBeLetGoIsSaidSoAndNotOfferedInALoop() async throws {
        let (f, _) = try await open("Mine\n", otherVersions: ["Theirs\n"])
        f.session.versions = Stuck(versions: [try await otherVersion(of: f)])
        await f.session.keepThisVersion(over: try await otherVersion(of: f))
        #expect(f.session.conflict == nil && f.session.errorMessage != nil)
    }

    private struct Stuck: NoteVersionStore {
        let versions: [ConflictingVersion]
        func conflictingVersions(of url: URL) -> [ConflictingVersion] { versions }
        func resolve(_ version: ConflictingVersion, of url: URL) {}
    }

    // MARK: What the index reports of the session's own save

    @Test func theIndexReportingTheSessionsOwnSaveDoesNotReadTheFileAgain() async throws {
        let f = try Fixture("one\n")
        await f.open()
        f.type("one\ntwo\n")
        await f.session.save()
        let saved = try #require(FileStamp(of: f.url))
        // a change that the stamp cannot tell from our own save is not looked for by this report alone (the app coming forward looks, with no stamp)
        try f.changeOnDisk("one\nTWO\n")
        let loads = f.session.loadCount
        await f.session.diskMayHaveChanged(indexHolds: saved)
        #expect(f.session.loadCount == loads)
        await f.session.diskMayHaveChanged(indexHolds: FileStamp(modified: .distantPast, byteCount: 1))      // a stamp that is not ours: looked at
        #expect(f.session.text == "one\nTWO\n")
    }

    @Test func aReportWithNoStampIsAlwaysLookedAt() async throws {
        let f = try Fixture("one\n")
        await f.open()
        f.type("one\ntwo\n")
        await f.session.save()
        try f.changeOnDisk("one\nTWO\n")
        await f.session.diskMayHaveChanged()      // the app coming forward
        #expect(f.session.text == "one\nTWO\n")
    }
}

/// What the formatting controls do to a note's text, over a plain string standing for the text view.
@MainActor @Suite struct FormattingSessionTests {
    @MainActor private final class Text: EditableText {
        var content: String
        var selection: NSRange
        var isComposing = false
        init(_ content: String, at selection: NSRange) { self.content = content; self.selection = selection }
        func apply(_ edit: TextEdit, selection: NSRange?) {
            content = edit.applied(to: content)
            self.selection = selection ?? edit.selection
        }
    }

    private func session(over text: Text) -> FormattingSession {
        let session = FormattingSession()
        session.text = { text }
        session.canEdit = { true }
        return session
    }

    @Test func boldOnASelectionWrapsItAndAgainTakesItOff() {
        let text = Text("see text now\n", at: NSRange(location: 4, length: 4))
        let session = session(over: text)
        session.toggle(.bold)
        #expect(text.content == "see **text** now\n")
        session.toggle(.bold)
        #expect(text.content == "see text now\n")
    }

    @Test func boldAtAnEmptyCaretWaitsForWhatIsTyped() {
        let text = Text("see  now\n", at: NSRange(location: 4, length: 0))
        let session = session(over: text)
        session.toggle(.bold)
        #expect(text.content == "see  now\n" && session.format.bold && session.pending.location == 4)
        #expect(session.typeStyled("h", at: NSRange(location: 4, length: 0), in: text))
        #expect(text.content == "see **h** now\n")
        session.toggle(.bold)    // asked for again after typing: no longer pending
    }

    @Test func movingTheCaretForgetsWhatWasAskedFor() {
        let text = Text("see  now\n", at: NSRange(location: 4, length: 0))
        let session = session(over: text)
        session.toggle(.italic)
        #expect(session.format.italic)
        session.selectionMoved(to: NSRange(location: 0, length: 0))
        #expect(!session.format.italic)
    }

    @Test func blockStylesAndCheckingATaskChangeOnlyTheirLine() {
        let text = Text("one\ntwo\n", at: NSRange(location: 5, length: 0))
        let session = session(over: text)
        session.toggle(.task)
        #expect(text.content == "one\n- [ ] two\n")
        session.toggleChecked()
        #expect(text.content == "one\n- [x] two\n")
        session.toggleChecked(atLineStart: 4)
        #expect(text.content == "one\n- [ ] two\n")
    }

    @Test func theMenusPropertiesChangeFollowsTheTextAsTheModelParsedIt() {
        let session = session(over: Text("", at: NSRange(location: 0, length: 0)))
        session.textChanged(to: "Body", propertiesShown: false)
        #expect(session.propertiesChange == .add)
        session.textChanged(to: "---\na: b\n---\nBody", propertiesShown: true)
        #expect(session.propertiesChange == .remove)
        session.textChanged(to: "---\nnested:\n  a: 1\n---\nBody", propertiesShown: false)
        #expect(session.propertiesChange == nil)
        session.textChanged(to: "---\na: b\n---\nBody", propertiesShown: nil)      // no model for this text: it is read
        #expect(session.propertiesChange == .remove)
    }

    @Test func nothingChangesWhenTheNoteCannotBeEdited() {
        let text = Text("one\n", at: NSRange(location: 0, length: 0))
        let session = session(over: text)
        session.canEdit = { false }
        session.toggle(.bullet)
        #expect(text.content == "one\n")
    }

    @Test func aTableCellTakesInlineFormattingAndNothingElse() {
        let note = Text("one\n", at: NSRange(location: 0, length: 0))
        let cell = Text("cell", at: NSRange(location: 0, length: 4))
        let session = session(over: note)
        session.cell = { cell }
        session.toggle(.bold)
        session.toggle(.bullet)
        #expect(cell.content == "**cell**" && note.content == "one\n")
    }
}
