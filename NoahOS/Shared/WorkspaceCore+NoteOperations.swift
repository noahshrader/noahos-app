import Foundation

/// Creating, renaming, moving and trashing a note, as the person does it. The result is shown in the same turn: the index is patched (`WorkspaceIndex.moving`, `removing`,
/// `adding`), and the selection, the pins and folds and what is open on the note follow, the open note being the same one under its new name, with its text, caret and undo.
/// The file work follows in the background, with the edits typed meanwhile kept in the buffer (`NoteFileSession.hold`); when it is done the workspace is scanned to confirm the
/// result, and if the disk refused, what was shown is put back and the person is told why. Nothing is scanned before the file work: the index already has what the link
/// rewriting needs.
extension WorkspaceCore {
    // MARK: Creating

    /// A note named `title` in `folder` (the open one), with `contents`; it opens with the caret in it. With no title it is New Note's: it is called Untitled (or
    /// Untitled 2 where that is taken) once something is typed in it, and until then it has no name, which the person is asked for, and is thrown away if they
    /// leave it so (`blankNotes`).
    func newNote(title: String? = nil, inFolder folder: String? = nil, contents: Data = Data()) {
        let folder = folder ?? currentFolder
        guard let root = workspaceURL, pendingFolderMove == nil, permitsAdding(to: folder) else { return }
        let id: String
        do { id = try WorkspaceOperations.availableNoteID(titled: title ?? Self.untitled, inFolder: folder, root: root) }
        catch { errorMessage = "The note could not be created. \(error.localizedDescription)"; return }
        let text = String(decoding: contents, as: UTF8.self)
        let now = Date()
        let record = NoteRecord(id: id, title: NotePath.title(of: id), folder: folder, modified: now, created: now,
                                byteCount: contents.count, tags: [], contentSkipped: false)
        let token = noteOperations.begin([id]), epoch = noteOperations.epoch
        notesBeingMade.insert(id)
        if title == nil && contents.isEmpty { blankNotes.insert(id) }
        Signposts.measure("note.create.show") {
            show(patched: index.adding(record, text: text))
            open(noteID: id, focus: true)
        }
        noteOperations.queue { [self] in
            await Signposts.measuring("note.create") {
                let created = await offMain { Result { try WorkspaceOperations.create(noteWithID: id, root: root, contents: contents) } }
                guard noteOperations.isCurrent(epoch) else { return }      // another workspace is open now: nothing of this one is shown
                notesBeingMade.remove(id)
                switch created {
                case .success:
                    noteWasMade(id)
                case .failure(let error):
                    let sessions = openSessions(of: id)
                    sessions.forEach { $0.discard() }                       // before the editors close: nothing of a note that was never made is written
                    show(patched: index.removing([id]))
                    openNotesLeft([id], neighbour: nil)
                    errorMessage = "The note could not be created. \(error.localizedDescription)"
                }
                endNoteOperation(token)
            }
        }
    }

    /// What a note that is made with no name is called.
    static let untitled = "Untitled"

    /// The title a note is shown with: its name, or none while it has not been given one (`blankNotes`), where the title field shows its placeholder.
    /// A day's note in the planner (`DailyNote.day(ofNote:)`, while dailies are kept) is shown with its day written out (`DailyNote.displayedTitle`), not as its file is named.
    func displayedTitle(of id: String) -> String {
        if blankNotes.contains(id) { return "" }
        return state.plannerFolder.flatMap { DailyNote.displayedTitle(ofNote: id, planner: $0) } ?? NotePath.title(of: id)
    }

    /// The person typed in the note: it is a note of its own now, called as it was made (Untitled), and no longer thrown away when left.
    func noteWasEdited(_ id: String) { blankNotes.remove(id) }

    /// The person has gone from the note: if it has no name and nothing in it, it is deleted, as if it had not been made.
    func discardIfBlank(_ id: String) {
        guard blankNotes.contains(id) else { return }
        Task {
            await noteOperations.settled(id)      // one that is still being made is deleted when it is
            guard blankNotes.contains(id), openSessions(of: id).isEmpty else { return }      // not if it is open again
            blankNotes.remove(id)
            trash(id, discarding: true)
        }
    }

    // MARK: Renaming and moving

    /// Renames the note, and keeps the links to it working. The title is checked as any rename is.
    func rename(_ id: String, to typed: String) {
        guard let root = workspaceURL, index.notesByID[id] != nil, canChange(id) else { return }
        var title = typed
        if let planner = state.plannerFolder, let day = DailyNote.day(ofNote: id, planner: planner) {      // a day's note is named for its day: what is typed over its title is that, or the end of its name
            guard let name = DailyNote.fileTitle(forTyped: typed, ofDay: day) else {
                errorMessage = "The note could not be renamed. A day’s note is named for its date; only what follows the date can change."
                return
            }
            title = name
        }
        let newID: String
        do { newID = try WorkspaceOperations.renamedID(id, to: title, root: root) }
        catch { errorMessage = "The note could not be renamed. \(error.localizedDescription)"; return }
        guard newID != id else { return }
        blankNotes.remove(id)      // it has its name
        movingNote(id, to: newID, failure: "The note could not be renamed", done: "Renamed",
                   with: { root, index in try NoteRenamer.rename(id, to: title, root: root, index: index) })
    }

    /// Moves the note into `folder` (never the top of the workspace), and keeps the links to it working. Nothing happens where it already is. A note that is open and leaves the
    /// list that is shown is closed, as a trashed one is, and the list stays where it is (to move the notes of a folder one after another); one that is still in the list (All
    /// Notes, a tag) stays open.
    func moveNote(_ id: String, into folder: String) {
        guard let root = workspaceURL, let note = index.notesByID[id], note.folder != folder, !folder.isEmpty, permitsAdding(to: folder), canChange(id) else { return }
        let newID: String
        do { newID = try WorkspaceOperations.movedID(id, into: folder, root: root) }
        catch { errorMessage = "The note could not be moved. \(error.localizedDescription)"; return }
        movingNote(id, to: newID, failure: "The note could not be moved", done: "Moved", closesWhenUnlisted: true,
                   with: { root, index in try NoteRenamer.move(id, into: folder, root: root, index: index) })
    }

    /// Shows the note as already at `newID`, and has `work` (which does it on disk, and rewrites the links to it) done in the background. The task returned ends when it is done
    /// and the workspace has been asked to confirm it.
    @discardableResult
    func movingNote(_ id: String, to newID: String, failure: String, done: String, closesWhenUnlisted: Bool = false,
                    with work: @escaping @Sendable (URL, WorkspaceIndex) throws -> RenameResult) -> Task<Void, Never> {
        guard let root = workspaceURL else { return Task {} }
        let before = index                                           // as the links to the note are in it now: what the rewriting goes by
        let sessions = openSessions(of: id)
        let wasOpen = noteSelection == id
        let token = noteOperations.begin([id, newID]), epoch = noteOperations.epoch
        Signposts.measure("note.relocate.show") {
            sessions.forEach { $0.hold() }                           // what is typed stays in the buffer until the file is where it is going
            applyMoves([id: newID])
            if closesWhenUnlisted, wasOpen, !noteGroups.contains(where: { $0.notes.contains { $0.id == newID } }) { noteSelection = nil }
        }
        return noteOperations.queue { [self] in
            await Signposts.measuring("note.relocate", done) {
                await saveOpenNotes(held: sessions)
                let moved = await offMain { Result { try work(root, before) } }
                guard noteOperations.isCurrent(epoch) else { return }      // another workspace is open now: nothing of this one is shown
                switch moved {
                case .success(let result):
                    if result.newID != newID { applyMoves([newID: result.newID]) }      // the disk named it otherwise than was shown: it follows the disk
                    sessions.forEach { $0.finishMove(at: root.appendingPathComponent(result.newID)) }
                    if let notice = linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount) { addNotice(notice) }
                case .failure(let error):
                    applyMoves([newID: id])                                        // put back what was shown
                    sessions.forEach { $0.finishMove(at: nil) }
                    errorMessage = "\(failure). \(error.localizedDescription)"
                }
                endNoteOperation(token)
            }
        }
    }

    /// Notes were renamed or moved (`moves`: old id to new): at once, the index, what the workspace's settings hold for them, and what is open on them follow. Also what puts it
    /// back if the disk refuses.
    func applyMoves(_ moves: [String: String]) {
        for (old, new) in moves where blankNotes.remove(old) != nil { blankNotes.insert(new) }      // a note moved to another folder is as blank as it was
        show(patched: index.moving(moves)) { settings in for (old, new) in moves { settings.renamed(old, to: new) } }
        openNotesMoved(moves)
    }

    // MARK: Trashing

    /// Trashes the note: it goes where `WorkspaceOperations.trash` puts it (the system's Trash, or Recently Deleted for a file in iCloud Drive), and its pin goes with it. What was
    /// typed in it is saved first, so that “Put Back” brings the edits too. `discarding`: a note with nothing in it that was never named (`discardIfBlank`) is deleted instead,
    /// for good, and is left as it is if it has something in it. `removingAttachments`: the files only this note uses (`WorkspaceIndex.attachmentsOnlyUsed`) go the same way, once
    /// the note has.
    func trash(_ id: String, discarding: Bool = false, removingAttachments: Bool = false) {
        guard let root = workspaceURL, let record = index.notesByID[id], canChange(id) else { return }
        let files = removingAttachments ? index.attachmentsOnlyUsed(by: id) : []
        let sessions = openSessions(of: id)
        let text = index.texts[id]
        let wasPinned = state.pins.contains(id), folds = state.foldedHeadings(in: id)
        let neighbour = noteSelection == id ? NoteListing.neighbour(of: id, in: noteGroups) : nil
        let token = noteOperations.begin([id]), epoch = noteOperations.epoch
        Signposts.measure("note.trash.show") {
            sessions.forEach { $0.hold() }                           // what is typed is kept until the note is saved, where it is, and gone to the Trash
            show(patched: index.removing([id])) { $0.removed(id) }
            openNotesLeft([id], neighbour: neighbour)
        }
        noteOperations.queue { [self] in
            await Signposts.measuring("note.trash") {
                await saveOpenNotes(held: sessions)                  // so “Put Back” brings the edits too
                let trashed = await offMain { Result { try discarding ? WorkspaceOperations.discardEmpty(id, root: root) : WorkspaceOperations.trash(id, root: root) } }
                guard noteOperations.isCurrent(epoch) else { return }      // another workspace is open now: nothing of this one is shown
                if case .failure(let error) = trashed {
                    show(patched: index.adding(record, text: text)) { settings in        // put back what was shown
                        if wasPinned { settings.pins.append(id) }
                        settings.setFoldedHeadings(folds, in: id)
                    }
                    errorMessage = "“\(record.title)” could not be \(trashVerb). \(error.localizedDescription)"
                } else if !files.isEmpty {
                    let left = await offMain { WorkspaceOperations.trashFiles(files, root: root) }
                    if !left.isEmpty { errorMessage = "“\(record.title)” was \(trashVerb), but \(left.count == 1 ? "one of its files" : "\(left.count) of its files") could not be." }
                }
                sessions.forEach { $0.discard() }
                endNoteOperation(token)
            }
        }
    }

    // MARK: What the operations share

    /// Whether the note may be changed now: not while a folder is being moved, and not while it is itself being changed.
    func canChange(_ id: String) -> Bool {
        if pendingFolderMove != nil { return false }
        guard !noteOperations.isBusy(id) else {
            addNotice("“\(index.notesByID[id]?.title ?? NotePath.title(of: id))” is still being changed. Try again in a moment.")
            return false
        }
        return true
    }

    /// An operation's file work is done: when none is left the workspace is scanned, to confirm what was shown and take in whatever else changed meanwhile, and what waited for them
    /// goes on.
    private func endNoteOperation(_ token: UUID) {
        noteOperations.end(token)
        reloadsWhenSettled = true
        reloadIfSettled()
    }
}
