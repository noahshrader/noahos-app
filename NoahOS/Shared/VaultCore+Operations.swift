import Foundation

/// What changes the vault as the person does it, other than a note's own making, renaming, moving and trashing (`VaultCore+NoteOperations`): a new folder, and renaming, moving
/// or trashing a folder. The file work is Core's (`VaultOperations`, `FolderMover`: the same tested code for both apps); this decides what the app does around it: saving what is
/// typed first, reading the vault again, and showing the result. A folder that is renamed or moved is shown in its new place at once (`pendingFolderMove`), and what the vault's
/// settings hold for it follows it in the same step as the scan that shows it.
extension VaultCore {
    /// What a piece of file work produced: the note or folder it concerns, and anything the person should be told. Work that moves notes about says which (`moves`, old id
    /// to new), which it left where they were (`left`) and whether it removed the folder they were in.
    struct Outcome: Sendable { var id: String; var notice: String? = nil; var moves: [String: String] = [:]; var left: [String] = []; var folderIsGone = false }

    // MARK: Folders

    /// A folder, which starts with a note, since folders show once they hold one; that note opens with the caret in it.
    func newFolder(named name: String, inFolder parent: String) {
        guard permitsAdding(to: parent) else { return }
        perform("The folder could not be created") { root in
            let path = try VaultOperations.createFolder(named: name, inFolder: parent, root: root)
            return Outcome(id: try VaultOperations.createNote(titled: VaultCore.untitled, inFolder: path, root: root))
        } then: { self.open(noteID: $0, focus: true) }
    }

    /// Moves the folder, with everything in it, to the Trash, after the open notes are saved (so “Put Back” brings their edits too). What the vault's settings hold for it goes
    /// (`VaultState.removedFolder`), and so do the windows and the selection that were in it. Nothing happens while a folder is being moved or a note changed.
    func trashFolder(_ folder: String) {
        guard pendingFolderMove == nil, !isOperating, permitsChanging(folder) else { return }
        let name = FolderPath.name(of: folder), epoch = noteOperations.epoch
        Task {
            await saveOpenNotes()
            guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: its folder of that name is not this one
            perform("“\(name)” could not be \(trashVerb)") { root in
                try VaultOperations.trashFolder(folder, root: root)
                return Outcome(id: folder)
            } then: { _ in
                self.updateState { $0.removedFolder(folder) }
                self.relocateOpenNotes { FolderPath.isWithin($0, folder: folder) ? nil : $0 }
                if let note = self.noteSelection, FolderPath.isWithin(note, folder: folder) { self.noteSelection = nil }
            }
        }
    }

    /// A folder dragged into another folder (`parent`, `""` for the top level), with everything in it. `placement` is where it was dropped among that folder's subfolders
    /// (`names` as shown, `index` the slot), when it was dropped between them. Returns whether it was taken up: not when the folder is already there (dropping on its own
    /// level is a reorder), would go inside itself, or another move is still being made.
    @discardableResult
    func moveFolder(_ folder: String, into parent: String, placement: (names: [String], index: Int)? = nil) -> Bool {
        guard beginFolderMove(folder, into: parent, placement: placement) else { return false }
        Task { await finishFolderMove(folder, into: parent, placement: placement) }
        return true
    }

    /// `moveFolder`, which returns once the folder is where it is going (or the person has been told why it is not). False if it was not taken up.
    func movingFolder(_ folder: String, into parent: String) async -> Bool {
        guard beginFolderMove(folder, into: parent, placement: nil) else { return false }
        await finishFolderMove(folder, into: parent, placement: nil)
        return true
    }

    private func beginFolderMove(_ folder: String, into parent: String, placement: (names: [String], index: Int)?) -> Bool {
        guard FolderPath.canMove(folder, into: parent), pendingFolderMove == nil, !isOperating, permitsChanging(folder), permitsAdding(to: parent) else { return false }
        pendingFolderMove = PendingFolderMove(folder: folder, parent: parent, name: FolderPath.name(of: folder),
                                              placement: placement.map { PendingFolderMove.Placement(names: $0.names, index: $0.index) })
        return true
    }

    private func finishFolderMove(_ folder: String, into parent: String, placement: (names: [String], index: Int)?) async {
        let name = FolderPath.name(of: folder)
        await relocate(folder, failure: "The folder could not be moved", done: "Moved", with: { root, index in try FolderMover.move(folder, into: parent, root: root, index: index) }) {
            $0.movedFolder(from: folder, to: $1)
            if let placement { $0.placeFolder(name, in: parent, among: placement.names, at: placement.index) }
        }
    }

    /// A folder renamed to `name`, with everything in it, links to its notes made to say so: the sidebar shows the new name at once, in the folder's place, while the disk
    /// catches up. Nothing happens if the name is as it was, or empty.
    func renameFolder(_ folder: String, to name: String) {
        folderRenameAsked(folder)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != FolderPath.name(of: folder), pendingFolderMove == nil, !isOperating, permitsChanging(folder) else { return }
        do { _ = try VaultOperations.validName(name) } catch {
            errorMessage = "The folder could not be renamed. \(error.localizedDescription)"
            return
        }
        pendingFolderMove = PendingFolderMove(folder: folder, parent: FolderPath.parent(of: folder), name: name, placement: nil)
        Task {
            await relocate(folder, failure: "The folder could not be renamed", done: "Renamed", with: { root, index in try FolderMover.rename(folder, to: name, root: root, index: index) }) {
                $0.renamedFolder(from: folder, to: $1)
            }
        }
    }

    /// What it takes to put `folder` somewhere else on disk, whichever way (`work` does it, and the links to its notes), while `pendingFolderMove` shows it there: the open notes
    /// saved first; then, in the one step that shows the vault as it is now, the settings that name it (`update` is given its new path) and the selection follow it and the
    /// pending move ends, so the sidebar never shows the folder gone from where it was before it is shown where it is. Scans asked for meanwhile wait until then (`reload`).
    func relocate(_ folder: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> FolderMoveResult,
                  update: @escaping (inout VaultState, String) -> Void) async {
        let epoch = noteOperations.epoch
        defer { if noteOperations.isCurrent(epoch) { endFolderMove() } }
        let selectedFolder = sidebarSelection, selectedNote = noteSelection
        await saveOpenNotes()          // the open notes, which may move or have their links rewritten
        await refreshIndex()
        guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: its folders are not these
        let before = index
        let newPath = await perform(failure, work: { root in
            let result = try work(root, before)
            return Outcome(id: result.newPath, notice: linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount))
        }, arriving: { outcome in
            let newPath = outcome.id
            self.updateState { update(&$0, newPath) }
            if case .folder(let path)? = selectedFolder, self.sidebarSelection == selectedFolder {
                self.sidebarSelection = .folder(FolderPath.afterMoving(path, from: folder, to: newPath))
            }
            if let note = selectedNote, self.noteSelection == note { self.noteSelection = FolderPath.afterMoving(note, from: folder, to: newPath) }
            self.pendingFolderMove = nil
        })
        if let newPath { relocateOpenNotes { FolderPath.afterMoving($0, from: folder, to: newPath) } }
    }

    /// The folder is where it is going, or is not going: what the watcher saw meanwhile is scanned now.
    private func endFolderMove() {
        pendingFolderMove = nil
        reloadIfSettled()
    }

    // MARK: Plumbing

    /// Runs file work off the main actor and waits for the index to see it. Returns the note or folder it made, or nil after telling the person why it could not. `arriving` is
    /// given what it produced just before the index that has it is shown (`refreshIndex(arriving:)`).
    @discardableResult
    func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome) async -> String? {
        await perform(failure, work: work, arriving: nil)
    }

    func perform(_ failure: String, work: @escaping @Sendable (URL) throws -> Outcome, arriving: ((Outcome) -> Void)?) async -> String? {
        guard let root = vaultURL else { return nil }
        do {
            let outcome = try await offMain { try work(root) }
            await refreshIndex(arriving: arriving.map { arriving in { arriving(outcome) } })
            if let notice = outcome.notice { addNotice(notice) }
            return outcome.id
        } catch {
            errorMessage = "\(failure). \(error.localizedDescription)"
            return nil
        }
    }

    /// `perform`, continuing with the result in the background.
    func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome, then next: @escaping (String) -> Void) {
        Task { if let id = await perform(failure, work) { next(id) } }
    }
}
