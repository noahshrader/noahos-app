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
        func type(_ text: String) { box.buffer = text; session.textDidChange() }
        func changeOnDisk(_ text: String) throws { try Data(text.utf8).write(to: url) }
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
