import Foundation

/// Creating, renaming, moving and deleting a note, as the person does it on the phone: the Mac's way (`VaultStore+NoteOperations`). The result is shown in the same
/// turn: the index is patched (`VaultIndex.moving`, `removing`, `adding`), and the selections, the pins and folds and the reader screen follow, the screen being the
/// same one under its new name, with its text, caret and undo (`OpenReaders`). The file work follows in the background, with the edits typed meanwhile kept in the
/// buffer (`NoteFileSession.hold`); when it is done the vault is scanned to confirm the result, and if the disk refused, what was shown is put back and the person is told
/// why. Nothing is scanned before the file work: the index already has what the link rewriting needs.
extension PhoneVault {
    /// Whether a note operation is on the way: a scan, or an operation on a folder, would meet the disk half way.
    var isOperating: Bool { noteOperations.isOperating }

    // MARK: Creating

    /// A note with no text, named Untitled, in `folder`; it opens with the caret in it.
    func newNote(inFolder folder: String? = nil) {
        let folder = folder ?? currentFolder
        guard let root = url, pendingFolderMove == nil, permitsAdding(to: folder) else { return }
        let id: String
        do { id = try VaultOperations.availableNoteID(titled: "Untitled", inFolder: folder, root: root) }
        catch { addNotice("The note could not be created. \(error.localizedDescription)"); return }
        let now = Date()
        let record = NoteRecord(id: id, title: FolderPath.noteTitle(of: id), folder: folder, modified: now, created: now, byteCount: 0, tags: [], contentSkipped: false)
        let token = noteOperations.begin([id]), epoch = noteOperations.epoch
        notesBeingMade.insert(id)
        Signposts.measure("note.create.show") {
            show(patched: index.adding(record, text: ""))
            noteToFocus = id
            open(noteID: id)
        }
        noteOperations.queue { [self] in
            await Signposts.measuring("note.create") {
                let created = await Task.detached(priority: .userInitiated) { Result { try VaultOperations.create(noteWithID: id, root: root, contents: Data()) } }.value
                guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: nothing of this one is shown
                notesBeingMade.remove(id)
                if case .failure(let error) = created {
                    show(patched: index.removing([id]))
                    dropSelections(of: [id])
                    if noteToFocus == id { noteToFocus = nil }
                    addNotice("The note could not be created. \(error.localizedDescription)")
                }
                endNoteOperation(token)
            }
        }
    }

    // MARK: Renaming and moving

    /// Renames the note, and keeps the links to it working. The title is checked as any rename is.
    func rename(_ id: String, to title: String) {
        guard let root = url, index.notesByID[id] != nil, canChange(id) else { return }
        let newID: String
        do { newID = try VaultOperations.renamedID(id, to: title, root: root) }
        catch { addNotice("The note could not be renamed. \(error.localizedDescription)"); return }
        guard newID != id else { return }
        movingNote(id, to: newID, failure: "The note could not be renamed", done: "Renamed",
                   with: { root, index in try NoteRenamer.rename(id, to: title, root: root, index: index) })
    }

    /// Moves the note into `folder` (never the top of the vault), and keeps the links to it working. Nothing happens where it already is. A note
    /// that is open and leaves the list that is shown is closed, as a deleted one is; one that is still in the list stays open.
    func moveNote(_ id: String, into folder: String) {
        guard let root = url, let note = index.notesByID[id], note.folder != folder, !folder.isEmpty, permitsAdding(to: folder), canChange(id) else { return }
        let newID: String
        do { newID = try VaultOperations.movedID(id, into: folder, root: root) }
        catch { addNotice("The note could not be moved. \(error.localizedDescription)"); return }
        movingNote(id, to: newID, failure: "The note could not be moved", done: "Moved", closesWhenUnlisted: true,
                   with: { root, index in try NoteRenamer.move(id, into: folder, root: root, index: index) })
    }

    /// Shows the note as already at `newID`, and has `work` (which does it on disk, and rewrites the links to it) done in the background. The
    /// task returned ends when it is done and the vault has been asked to confirm it.
    @discardableResult
    func movingNote(_ id: String, to newID: String, failure: String, done: String, closesWhenUnlisted: Bool = false,
                    with work: @escaping @Sendable (URL, VaultIndex) throws -> RenameResult) -> Task<Void, Never> {
        guard let root = url else { return Task {} }
        let before = index                                           // as the links to the note are in it now: what the rewriting goes by
        let sessions = readers.sessions(of: id)
        let wasOpen = noteSelection == id
        let token = noteOperations.begin([id, newID]), epoch = noteOperations.epoch
        Signposts.measure("note.relocate.show") {
            sessions.forEach { $0.hold() }                           // what is typed stays in the buffer until the file is where it is going
            applyMoves([id: newID])
            if closesWhenUnlisted, wasOpen, !noteGroups.contains(where: { $0.notes.contains { $0.id == newID } }) { noteSelection = nil }
        }
        return noteOperations.queue { [self] in
            await Signposts.measuring("note.relocate", done) {
                await readers.saveAll(held: sessions)
                let moved = await Task.detached(priority: .userInitiated) { Result { try work(root, before) } }.value
                guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: nothing of this one is shown
                switch moved {
                case .success(let result):
                    if result.newID != newID { applyMoves([newID: result.newID]) }      // the disk named it otherwise than was shown: it follows the disk
                    sessions.forEach { $0.finishMove(at: root.appendingPathComponent(result.newID)) }
                    if let message = linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount) { addNotice(message) }
                case .failure(let error):
                    applyMoves([newID: id])                                        // put back what was shown
                    sessions.forEach { $0.finishMove(at: nil) }
                    addNotice("\(failure). \(error.localizedDescription)")
                }
                endNoteOperation(token)
            }
        }
    }

    /// Notes were renamed or moved (`moves`: old id to new): at once, the index, what the vault's settings hold for them, the reader screens (the same screens, under
    /// their new ids) and the selections follow. Also what puts it back if the disk refuses.
    private func applyMoves(_ moves: [String: String]) {
        show(patched: index.moving(moves)) { state in for (old, new) in moves { state.renamed(old, to: new) } }
        readers.moved(moves)
        if let note = noteSelection, let new = moves[note] { noteSelection = new }
        if let note = inboxTab.note, let new = moves[note] { inboxTab.note = isInInbox(new) ? new : nil }          // a note that left a tab's folder is not open there
        if let note = plannerTab.note, let new = moves[note] { plannerTab.note = isInPlanner(new) ? new : nil }
    }

    // MARK: Deleting

    /// Deletes the note: it goes where `VaultOperations.trash` puts it (the system's Recently Deleted for a file in iCloud Drive), and its pin goes with it. What was typed
    /// in it is saved first, so that “Put Back” brings the edits too.
    func delete(_ id: String) {
        guard let root = url, let record = index.notesByID[id], canChange(id) else { return }
        let sessions = readers.sessions(of: id)
        let text = index.texts[id]
        let wasPinned = state.pins.contains(id), folds = state.foldedHeadings(in: id)
        let token = noteOperations.begin([id]), epoch = noteOperations.epoch
        Signposts.measure("note.trash.show") {
            sessions.forEach { $0.hold() }                           // what is typed is kept until the note is saved, where it is, and gone to the Trash
            show(patched: index.removing([id])) { $0.removed(id) }
            dropSelections(of: [id])
        }
        noteOperations.queue { [self] in
            await Signposts.measuring("note.trash") {
                await readers.saveAll(held: sessions)
                let trashed = await Task.detached(priority: .userInitiated) { Result { try VaultOperations.trash(id, root: root) } }.value
                guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: nothing of this one is shown
                if case .failure(let error) = trashed {
                    show(patched: index.adding(record, text: text)) { state in        // put back what was shown
                        if wasPinned { state.pins.append(id) }
                        state.setFoldedHeadings(folds, in: id)
                    }
                    addNotice("“\(record.title)” could not be deleted. \(error.localizedDescription)")
                }
                sessions.forEach { $0.discard() }
                endNoteOperation(token)
            }
        }
    }

    /// No selection names a note that is gone.
    private func dropSelections(of ids: Set<String>) {
        if let note = noteSelection, ids.contains(note) { noteSelection = nil }
        if let note = inboxTab.note, ids.contains(note) { inboxTab.note = nil }
        if let note = plannerTab.note, ids.contains(note) { plannerTab.note = nil }
    }

    // MARK: What the operations share

    /// Whether the note may be changed now: not while a folder is being moved, and not while it is itself being changed.
    private func canChange(_ id: String) -> Bool {
        if pendingFolderMove != nil { return false }
        guard !noteOperations.isBusy(id) else {
            addNotice("“\(index.notesByID[id]?.title ?? FolderPath.noteTitle(of: id))” is still being changed. Try again in a moment.")
            return false
        }
        return true
    }

    /// An operation's file work is done: when none is left the vault is scanned, to confirm what was shown and take in whatever else changed meanwhile.
    private func endNoteOperation(_ token: UUID) {
        noteOperations.end(token)
        reloadsWhenSettled = true
        reloadIfSettled()
    }
}
