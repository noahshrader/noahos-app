import Foundation

/// The notes that have an operation on the way to disk, which the screen already shows as done: the ids each is about (a rename's old and new).
/// While any is, a scan is held back (it would show the disk half way) and a folder is not moved.
struct NoteOperations {
    private var inFlight: [UUID: Set<String>] = [:]
    /// The file work last asked for: the next waits for it, so that the disk is as the index it goes by says (a rewrite of links reads the notes where
    /// that index has them).
    fileprivate var lastWork: Task<Void, Never>?

    var isEmpty: Bool { inFlight.isEmpty }
    func isBusy(_ id: String) -> Bool { inFlight.values.contains { $0.contains(id) } }
    mutating func begin(_ ids: Set<String>) -> UUID {
        let token = UUID()
        inFlight[token] = ids
        return token
    }
    mutating func end(_ token: UUID) { inFlight[token] = nil }
}

/// Creating, renaming, moving and trashing a note, as the person does it. The result is shown in the same turn: the index is patched
/// (`VaultIndex.moving`, `removing`, `adding`), and the selection, the pins and folds, the windows and the open editor follow, the editor being
/// the same one under its new name, with its text, caret, scroll and undo. The file work follows in the background, with the edits typed meanwhile
/// kept in the buffer (`NoteFileSession.hold`); when it is done the vault is scanned to confirm the result, and if the disk refused, what was
/// shown is put back and the person is told why. Nothing is scanned before the file work: the index already has what the link rewriting needs.
extension VaultStore {
    /// Whether a note operation is on the way: a scan, or an operation on a folder, would meet the disk half way.
    var isOperating: Bool { !noteOperations.isEmpty }

    // MARK: Creating

    func newNote(title: String = "Untitled", inFolder folder: String? = nil, contents: Data = Data()) {
        let folder = folder ?? currentFolder
        guard let root = vaultURL, pendingFolderMove == nil, permitsAdding(to: folder) else { return }
        let id: String
        do { id = try VaultOperations.availableNoteID(titled: title, inFolder: folder, root: root) }
        catch { errorMessage = "The note could not be created. \(error.localizedDescription)"; return }
        let text = String(decoding: contents, as: UTF8.self)
        let now = Date()
        let record = NoteRecord(id: id, title: FolderPath.noteTitle(of: id), folder: folder, modified: now, created: now,
                                byteCount: contents.count, tags: [], contentSkipped: false)
        let token = noteOperations.begin([id])
        notesBeingMade.insert(id)
        Signposts.measure("note.create.show") {
            show(patched: index.adding(record, text: text))
            open(noteID: id, focus: true)
        }
        queue { [self] in
            await Signposts.measuring("note.create") {
                do {
                    try await Task.detached(priority: .userInitiated) { try VaultOperations.create(noteWithID: id, root: root, contents: contents) }.value
                    notesBeingMade.remove(id)
                    openEditors.filter { $0.noteID == id }.forEach { $0.load() }
                } catch {
                    notesBeingMade.remove(id)
                    show(patched: index.removing([id]))
                    for (window, editor) in windowEditors where editor.noteID == id { windowEditors[window] = nil; editor.file.discard() }
                    if noteSelection == id { noteSelection = nil }
                    errorMessage = "The note could not be created. \(error.localizedDescription)"
                }
                endNoteOperation(token)
            }
        }
    }

    // MARK: Renaming and moving

    func rename(_ id: String, to title: String) {
        guard let root = vaultURL, index.notesByID[id] != nil, canChange(id) else { return }
        let newID: String
        do { newID = try VaultOperations.renamedID(id, to: title, root: root) }
        catch { errorMessage = "The note could not be renamed. \(error.localizedDescription)"; return }
        guard newID != id else { return }
        movingNote(id, to: newID, failure: "The note could not be renamed", done: "Renamed",
                   with: { root, index in try NoteRenamer.rename(id, to: title, root: root, index: index) })
    }

    /// Moves the note into `folder` (never the top of the vault), and keeps the links to it working. Nothing happens where it already is. A note
    /// that is open and leaves the list that is shown is closed, as a trashed one is, and the list stays where it is (to move the notes of a folder one
    /// after another); one that is still in the list (All Notes, a tag) stays open.
    func moveNote(_ id: String, into folder: String) {
        guard let root = vaultURL, let note = index.notesByID[id], note.folder != folder, !folder.isEmpty, permitsAdding(to: folder), canChange(id) else { return }
        let newID: String
        do { newID = try VaultOperations.movedID(id, into: folder, root: root) }
        catch { errorMessage = "The note could not be moved. \(error.localizedDescription)"; return }
        movingNote(id, to: newID, failure: "The note could not be moved", done: "Moved", closesWhenUnlisted: true,
                   with: { root, index in try NoteRenamer.move(id, into: folder, root: root, index: index) })
    }

    /// Shows the note as already at `newID`, and has `work` (which does it on disk, and rewrites the links to it) done in the background. The
    /// task returned ends when it is done and the vault has been asked to confirm it.
    @discardableResult
    func movingNote(_ id: String, to newID: String, failure: String, done: String, closesWhenUnlisted: Bool = false,
                    with work: @escaping @Sendable (URL, VaultIndex) throws -> RenameResult) -> Task<Void, Never> {
        guard let root = vaultURL else { return Task {} }
        let before = index                                           // as the links to the note are in it now: what the rewriting goes by
        let editors = openEditors.filter { $0.noteID == id }
        let wasOpen = noteSelection == id
        let token = noteOperations.begin([id, newID])
        Signposts.measure("note.relocate.show") {
            applyMoves([id: newID])
            if closesWhenUnlisted, wasOpen, !noteGroups.contains(where: { $0.notes.contains { $0.id == newID } }) { noteSelection = nil }
        }
        return queue { [self] in
            await Signposts.measuring("note.relocate", done) {
                await saveEditors(held: editors)
                do {
                    let result = try await Task.detached(priority: .userInitiated) { try work(root, before) }.value
                    if result.newID != newID { applyMoves([newID: result.newID]) }      // the disk named it otherwise than was shown: it follows the disk
                    editors.forEach { $0.finishMove(at: root.appendingPathComponent(result.newID)) }
                    if let notice = linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount) { addNotice(notice) }
                } catch {
                    applyMoves([newID: id])                                        // put back what was shown
                    editors.forEach { $0.finishMove(at: nil) }
                    errorMessage = "\(failure). \(error.localizedDescription)"
                }
                endNoteOperation(token)
            }
        }
    }

    /// Notes were renamed or moved (`moves`: old id to new): at once, the index, what the vault's settings hold for them, the open editors
    /// (the same editors, under their new ids) and the selection follow. Also what puts it back if the disk refuses.
    private func applyMoves(_ moves: [String: String]) {
        show(patched: index.moving(moves)) { settings in for (old, new) in moves { settings.renamed(old, to: new) } }
        for editor in openEditors { if let new = moves[editor.noteID] { editor.beginMove(to: new) } }
        if let selected = noteSelection, let new = moves[selected] { noteSelection = new }
    }

    // MARK: Trashing

    func trash(_ id: String) {
        guard let root = vaultURL, let record = index.notesByID[id], canChange(id) else { return }
        let editors = openEditors.filter { $0.noteID == id }
        let text = index.texts[id]
        let wasPinned = state.pins.contains(id), folds = state.foldedHeadings(in: id)
        let neighbour = noteSelection == id ? NoteListing.neighbour(of: id, in: noteGroups) : nil
        let token = noteOperations.begin([id])
        Signposts.measure("note.trash.show") {
            editors.forEach { $0.file.hold() }                       // what is typed is kept until the note is saved, where it is, and gone to the Trash
            for (window, editor) in windowEditors where editor.noteID == id { windowEditors[window] = nil }
            show(patched: index.removing([id])) { $0.removed(id) }
            if noteSelection == id { noteSelection = neighbour }
        }
        queue { [self] in
            await Signposts.measuring("note.trash") {
                await saveEditors(held: editors)                    // so “Put Back” brings the edits too
                do {
                    try await Task.detached(priority: .userInitiated) { try VaultOperations.trash(id, root: root) }.value
                } catch {
                    show(patched: index.adding(record, text: text)) { settings in        // put back what was shown
                        if wasPinned { settings.pins.append(id) }
                        settings.setFoldedHeadings(folds, in: id)
                    }
                    errorMessage = "“\(record.title)” could not be moved to the Trash. \(error.localizedDescription)"
                }
                editors.forEach { $0.file.discard() }
                endNoteOperation(token)
            }
        }
    }

    // MARK: What the operations share

    /// Has the file work of an operation done after the file work of those asked for before it, each shown as done when it was asked for.
    @discardableResult
    private func queue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = noteOperations.lastWork
        let task = Task { await before?.value; await work() }
        noteOperations.lastWork = task
        return task
    }

    /// Whether the note may be changed now: not while a folder is being moved, and not while it is itself being changed.
    private func canChange(_ id: String) -> Bool {
        if pendingFolderMove != nil { return false }
        guard !noteOperations.isBusy(id) else {
            addNotice("“\(index.notesByID[id]?.title ?? FolderPath.noteTitle(of: id))” is still being changed. Try again in a moment.")
            return false
        }
        return true
    }

    /// Writes what is typed, in the notes about to move or go (`held`: where their files still are) and in the others, which links are about to be
    /// rewritten in.
    private func saveEditors(held: [NoteEditor]) async {
        for editor in held { await editor.file.saveBeforeMove() }
        for editor in openEditors where !held.contains(where: { $0 === editor }) { await editor.save() }
    }

    /// An operation's file work is done: when none is left the vault is scanned, to confirm what was shown and take in whatever else changed
    /// meanwhile, and what waited for them goes on.
    private func endNoteOperation(_ token: UUID) {
        noteOperations.end(token)
        reloadsWhenSettled = true
        reloadIfSettled()
        if !isOperating { resumeSettleWaiters() }
    }

    /// The scan that was held back while a folder or a note was being changed, if one was.
    func reloadIfSettled() {
        guard reloadsWhenSettled, pendingFolderMove == nil, !isOperating else { return }
        reloadsWhenSettled = false
        reload()
    }

    /// Returns when no note operation is on the way.
    func operationsSettled() async {
        guard isOperating else { return }
        await withCheckedContinuation { settleWaiters.append($0) }
    }

    func resumeSettleWaiters() {
        let waiting = settleWaiters
        settleWaiters = []
        waiting.forEach { $0.resume() }
    }
}
