import Foundation

/// What changes the vault from the phone, as the person does it, other than a note's own renaming, moving and deleting (`PhoneVault+NoteOperations`): a new folder,
/// renaming, moving or deleting a folder, and what the note's menu does to the file. The file work is Core's (`VaultOperations`, `FolderMover`,
/// `FormatCleanup`: the same tested code as the Mac); this decides what the app does around it: saving what is typed first, reading the vault again, and showing the
/// result. A folder that is renamed or moved is shown in its new place at once (`pendingFolderMove`), and what the vault's settings hold for it follows it in the same step
/// as the scan that shows it.
extension PhoneVault: InboxGuarded {
    /// The folder new notes go in: the open folder, else the vault root.
    var currentFolder: String { sidebarSelection?.folderPath ?? "" }

    /// A folder, which starts with a note, since folders show once they hold one (as on the Mac).
    func newFolder(named name: String, inFolder parent: String) {
        guard permitsAdding(to: parent) else { return }
        Task {
            guard let id = await perform("The folder could not be created", { root in
                let path = try VaultOperations.createFolder(named: name, inFolder: parent, root: root)
                return Outcome(id: try VaultOperations.createNote(titled: "Untitled", inFolder: path, root: root))
            }) else { return }
            noteToFocus = id
            open(noteID: id)
        }
    }

    /// Deletes the folder, with everything in it, the way a note is deleted (`VaultOperations.trashFolder`), and what the vault's settings hold for
    /// it goes (`VaultState.removedFolder`). The folder and the note that were open in it are left when the scan shows them gone
    /// (`leaveWhatIsGone`). Nothing happens while a folder is being moved or a note changed.
    func deleteFolder(_ folder: String) {
        guard pendingFolderMove == nil, !isOperating, permitsChanging(folder) else { return }
        let epoch = noteOperations.epoch
        Task {
            await readers.saveAll()
            guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: its folder of that name is not this one
            guard await perform("The folder could not be deleted", { root in
                try VaultOperations.trashFolder(folder, root: root)
                return Outcome(id: folder)
            }) != nil else { return }
            settings.update { $0.removedFolder(folder) }
        }
    }

    /// Renames the folder, with everything in it, and keeps the links to its notes working (as the Mac does: `FolderMover`): the list shows the new name at once, in
    /// the folder's place, while the disk catches up. Nothing happens for a name that is empty or as it was.
    func renameFolder(_ folder: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != FolderPath.name(of: folder), pendingFolderMove == nil, !isOperating, permitsChanging(folder) else { return }
        do { _ = try VaultOperations.validName(name) } catch {
            addNotice("The folder could not be renamed. \(error.localizedDescription)")
            return
        }
        pendingFolderMove = PendingFolderMove(folder: folder, parent: FolderPath.parent(of: folder), name: name, placement: nil)
        Task {
            await relocate(folder, failure: "The folder could not be renamed", done: "Renamed",
                           with: { root, index in try FolderMover.rename(folder, to: name, root: root, index: index) }) { $0.renamedFolder(from: folder, to: $1) }
        }
    }

    /// Moves the folder into `parent` (`""` is the top of the vault), with everything in it, and keeps the links to its notes working, showing it there at once.
    /// Nothing happens where it already is, or for a place inside itself.
    func moveFolder(_ folder: String, into parent: String) {
        guard FolderPath.canMove(folder, into: parent), pendingFolderMove == nil, !isOperating, permitsChanging(folder), permitsAdding(to: parent) else { return }
        pendingFolderMove = PendingFolderMove(folder: folder, parent: parent, name: FolderPath.name(of: folder), placement: nil)
        Task {
            await relocate(folder, failure: "The folder could not be moved", done: "Moved",
                           with: { root, index in try FolderMover.move(folder, into: parent, root: root, index: index) }) { $0.movedFolder(from: folder, to: $1) }
        }
    }

    /// What it takes to put `folder` somewhere else on disk, whichever way (`work` does it, and the links to its notes), while `pendingFolderMove` shows it there: the open
    /// notes saved first; then, in the one step that shows the vault as it is now, the settings that name it (`update` is given its new path) and the folder and note that are
    /// open follow it, and the pending move ends, so the list never shows the folder gone from where it was before it is shown where it is. Scans asked for meanwhile
    /// wait until then (`rescan`).
    private func relocate(_ folder: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> FolderMoveResult,
                          update: @escaping (inout VaultState, String) -> Void) async {
        let epoch = noteOperations.epoch
        defer { if noteOperations.isCurrent(epoch) { endFolderMove() } }
        let selectedFolder = sidebarSelection, selectedNote = noteSelection
        await readers.saveAll()          // the open notes, which may move or have their links rewritten
        await refreshIndex()
        guard noteOperations.isCurrent(epoch) else { return }      // another vault is open now: its folders are not these
        let before = index
        _ = await perform(failure, work: { root in
            let result = try work(root, before)
            return Outcome(id: result.newPath, notice: linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount))
        }, arriving: { outcome in
            let newPath = outcome.id
            self.settings.update { update(&$0, newPath) }
            if case .folder(let path)? = selectedFolder, self.sidebarSelection == selectedFolder {
                self.sidebarSelection = .folder(FolderPath.afterMoving(path, from: folder, to: newPath))
            }
            if let note = selectedNote, self.noteSelection == note { self.noteSelection = FolderPath.afterMoving(note, from: folder, to: newPath) }
            self.pendingFolderMove = nil
        })
    }

    /// The folder is where it is going, or is not going: what was asked for meanwhile is scanned now.
    private func endFolderMove() {
        pendingFolderMove = nil
        reloadIfSettled()
    }

    /// What the note's menu can do with its properties, as the index last read the note (an open note's own menu has the text as it is typed).
    func propertiesChange(for id: String) -> PropertiesChange? { index.texts[id].flatMap { NoteProperties.change(for: $0) } }

    /// Cleans up the note's formatting (`FormatCleanup`) in its file, after what was typed in it is saved; the open note reads it again as it
    /// does any change to its file. Said only when the note is left as it was for a reason.
    func cleanUpFormatting(_ id: String) {
        Task {
            await readers.saveAll()
            _ = await perform("“\(FormatCleanup.displayName(of: id))” could not be cleaned up") { root in
                let result = try FormatCleanup.cleanUp(fileAt: root.appendingPathComponent(id))
                return Outcome(id: id, notice: result == .declined ? FormatCleanup.declinedNotice(for: id) : nil)
            }
        }
    }

    /// Enables the note's properties or disables them, in its file, after what was typed in it is saved.
    func changeProperties(of id: String, _ change: PropertiesChange) {
        Task {
            await readers.saveAll()
            _ = await perform("The properties of “\(FormatCleanup.displayName(of: id))” could not be changed") { root in
                try NoteProperties.apply(change, toFileAt: root.appendingPathComponent(id), on: Date())
                return Outcome(id: id)
            }
        }
    }

    // MARK: Plumbing

    /// What a piece of file work produced: the note or folder it concerns, and anything the person should be told.
    struct Outcome: Sendable { var id: String; var notice: String? = nil }

    /// Runs file work off the main actor and waits for the index to see it. Returns the note or folder it concerns, or nil after telling the person
    /// why it could not. `arriving` is given what it produced just before the index that has it is shown (`refreshIndex(arriving:)`).
    private func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome) async -> String? {
        await perform(failure, work: work, arriving: nil)
    }

    private func perform(_ failure: String, work: @escaping @Sendable (URL) throws -> Outcome, arriving: ((Outcome) -> Void)?) async -> String? {
        guard let root = url else { return nil }
        do {
            let outcome = try await Task.detached(priority: .userInitiated) { try work(root) }.value
            await refreshIndex(arriving: arriving.map { arriving in { arriving(outcome) } })
            if let message = outcome.notice { addNotice(message) }
            return outcome.id
        } catch {
            addNotice("\(failure). \(error.localizedDescription)")
            return nil
        }
    }
}
