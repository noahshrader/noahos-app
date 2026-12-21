import Foundation

/// What changes the vault from the phone, as the person does it: a new note or folder, renaming or deleting a note. The file
/// work is Core's (`VaultOperations`, `NoteRenamer`: the same tested code as the Mac); this decides what the app does around it: saving
/// what is typed first, reading the vault again, and showing the result. A rename moves what the vault's settings (`.noahos/state.json`)
/// hold for the note (its pin, its folds, the note Goals reads) with it, in a write to the file as it is now (`VaultStateFile.update`).
extension PhoneVault: InboxGuarded {
    /// The folder new notes go in: the open folder, else the vault root.
    var currentFolder: String { sidebarSelection?.folderPath ?? "" }

    /// A note with no text, named Untitled, in `folder`; it opens with the caret in it.
    func newNote(inFolder folder: String? = nil) {
        let folder = folder ?? currentFolder
        guard permitsAdding(to: folder) else { return }
        Task {
            await Signposts.measuring("note.create") {
                guard let id = await perform("The note could not be created", { root in
                    Outcome(id: try VaultOperations.createNote(titled: "Untitled", inFolder: folder, root: root))
                }) else { return }
                openToWrite(id)
            }
        }
    }

    /// A folder, which starts with a note, since folders show once they hold one (as on the Mac).
    func newFolder(named name: String, inFolder parent: String) {
        guard permitsAdding(to: parent) else { return }
        Task {
            guard let id = await perform("The folder could not be created", { root in
                let path = try VaultOperations.createFolder(named: name, inFolder: parent, root: root)
                return Outcome(id: try VaultOperations.createNote(titled: "Untitled", inFolder: path, root: root))
            }) else { return }
            openToWrite(id)
        }
    }

    /// Opens a note that was just made, with the caret in it.
    private func openToWrite(_ id: String) {
        noteToFocus = id
        open(noteID: id)
    }

    /// Deletes the note: it goes where `VaultOperations.trash` puts it (the system's Recently Deleted for a file in iCloud Drive), and its
    /// pin goes with it. What was typed in it is saved first, so that closing it afterwards does not write it again.
    func delete(_ id: String) {
        Task {
            await Signposts.measuring("note.trash") {
                await saveOpenNote()
                guard await perform("The note could not be deleted", { root in
                    try VaultOperations.trash(id, root: root)
                    _ = try? VaultStateFile.update(in: root) { $0.removed(id) }     // a pin that names nothing is of no use; if it cannot be taken out, it stays
                    return Outcome(id: id)
                }) != nil else { return }
                if noteSelection == id { noteSelection = nil }
            }
        }
    }

    /// Deletes the folder, with everything in it, the way a note is deleted (`VaultOperations.trashFolder`), and what the vault's settings hold for
    /// it goes (`VaultState.removedFolder`). The folder and the note that were open in it are left when the scan shows them gone
    /// (`leaveWhatIsGone`). Nothing happens while a folder is being moved.
    func deleteFolder(_ folder: String) {
        guard !isMovingFolder, permitsChanging(folder) else { return }
        Task {
            await saveOpenNote()
            _ = await perform("The folder could not be deleted", { root in
                try VaultOperations.trashFolder(folder, root: root)
                _ = try? VaultStateFile.update(in: root) { $0.removedFolder(folder) }     // settings for what is gone are of no use; if they cannot be taken out, they stay
                return Outcome(id: folder)
            })
        }
    }

    /// Renames the note, and keeps the links to it working. The title is checked as any rename is.
    func rename(_ id: String, to title: String) {
        relocateNote(id, failure: "The note could not be renamed", done: "Renamed", with: { root, index in try NoteRenamer.rename(id, to: title, root: root, index: index) }) { newID in
            if self.noteSelection == id || self.noteSelection == nil { self.noteSelection = newID }
        }
    }

    /// Moves the note into `folder` (never the top of the vault), and keeps the links to it working. Nothing happens where it already is. A note
    /// that is open and leaves the list that is shown is closed, as a deleted one is; one that is still in the list stays open.
    func moveNote(_ id: String, into folder: String) {
        guard let note = index.notesByID[id], note.folder != folder, !folder.isEmpty, permitsAdding(to: folder) else { return }
        let wasOpen = noteSelection == id      // asked now: by the time it is moved, the scan has already left a note that is gone from its place
        relocateNote(id, failure: "The note could not be moved", done: "Moved", with: { root, index in try NoteRenamer.move(id, into: folder, root: root, index: index) }) { newID in
            guard wasOpen, self.noteSelection == nil || self.noteSelection == id else { return }      // not if another note was chosen meanwhile
            self.noteSelection = self.noteGroups.contains { $0.notes.contains { $0.id == newID } } ? newID : nil
        }
    }

    /// What it takes to rename a note or move it, whichever way (`work` does it, and the links to it): what was typed saved first, then what the
    /// vault's settings hold for the note (its pin, its folds, the note Goals reads) moved with it in a write to the file as it is now
    /// (`VaultStateFile.update`); `selecting` is then to say what is selected (given its new id).
    private func relocateNote(_ id: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> RenameResult,
                              selecting: @escaping (String) -> Void) {
        Task {
            await Signposts.measuring("note.relocate", done) {
                await saveOpenNote()             // this note, or one whose links are about to be rewritten
                await refreshIndex()             // so every note that links here, as of now, is updated
                let before = index
                guard let newID = await perform(failure, { root in
                    let result = try work(root, before)
                    var notices = [linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount)]
                    do { try VaultStateFile.update(in: root) { $0.renamed(id, to: result.newID) } }
                    catch { notices.append("\(done), but its pin and folds could not be moved to the new place: \(error.localizedDescription)") }
                    let message = notices.compactMap { $0 }.joined(separator: "\n\n")
                    return Outcome(id: result.newID, notice: message.isEmpty ? nil : message)
                }) else { return }
                selecting(newID)
            }
        }
    }

    /// Renames the folder, with everything in it, and keeps the links to its notes working (as the Mac does: `FolderMover`). Nothing happens for a
    /// name that is empty or as it was.
    func renameFolder(_ folder: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != FolderPath.name(of: folder), permitsChanging(folder) else { return }
        relocate(folder, failure: "The folder could not be renamed", done: "Renamed",
                 with: { root, index in try FolderMover.rename(folder, to: name, root: root, index: index) }) { $0.renamedFolder(from: folder, to: $1) }
    }

    /// Moves the folder into `parent` (`""` is the top of the vault), with everything in it, and keeps the links to its notes working.
    /// Nothing happens where it already is, or for a place inside itself.
    func moveFolder(_ folder: String, into parent: String) {
        guard FolderPath.canMove(folder, into: parent), permitsChanging(folder), permitsAdding(to: parent) else { return }
        relocate(folder, failure: "The folder could not be moved", done: "Moved",
                 with: { root, index in try FolderMover.move(folder, into: parent, root: root, index: index) }) { $0.movedFolder(from: folder, to: $1) }
    }

    /// What it takes to put `folder` somewhere else on disk, whichever way (`work` does it, and the links to its notes): the open note saved
    /// first, then what the vault's settings hold for the folder (its sort, its order among its folders, the pins and folds of its notes) moved
    /// with it in a write to the file as it is now (`update` is given its new path), and the folder and note that are open following it to where
    /// they are now, in the same step as the scan that has it is shown. Scans the watcher asks for meanwhile wait until then (`vaultChanged`).
    private func relocate(_ folder: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> FolderMoveResult,
                          update: @escaping @Sendable (inout VaultState, String) -> Void) {
        let selectedFolder = sidebarSelection, selectedNote = noteSelection
        isMovingFolder = true
        Task {
            defer { endFolderMove() }
            await saveOpenNote()             // the open note, which may move or have its links rewritten
            await refreshIndex()             // so every note that links into the folder, as of now, is updated
            let before = index
            _ = await perform(failure, work: { root in
                let result = try work(root, before)
                var notices = [linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount)]
                do { try VaultStateFile.update(in: root) { update(&$0, result.newPath) } }
                catch { notices.append("\(done), but its settings could not be moved to the new place: \(error.localizedDescription)") }
                let message = notices.compactMap { $0 }.joined(separator: "\n\n")
                return Outcome(id: result.newPath, notice: message.isEmpty ? nil : message)
            }, arriving: { newPath in
                if case .folder(let path)? = selectedFolder, self.sidebarSelection == selectedFolder {
                    self.sidebarSelection = .folder(FolderPath.afterMoving(path, from: folder, to: newPath))
                }
                if let note = selectedNote, self.noteSelection == note { self.noteSelection = FolderPath.afterMoving(note, from: folder, to: newPath) }
            })
        }
    }

    /// What the note's menu can do with its properties, as the index last read the note (an open note's own menu has the text as it is typed).
    func propertiesChange(for id: String) -> PropertiesChange? { index.texts[id].flatMap { NoteProperties.change(for: $0) } }

    /// Cleans up the note's formatting (`FormatCleanup`) in its file, after what was typed in it is saved; the open note reads it again as it
    /// does any change to its file. Said only when the note is left as it was for a reason.
    func cleanUpFormatting(_ id: String) {
        Task {
            await saveOpenNote()
            _ = await perform("“\(FormatCleanup.displayName(of: id))” could not be cleaned up") { root in
                let result = try FormatCleanup.cleanUp(fileAt: root.appendingPathComponent(id))
                return Outcome(id: id, notice: result == .declined ? FormatCleanup.declinedNotice(for: id) : nil)
            }
        }
    }

    /// Enables the note's properties or disables them, in its file, after what was typed in it is saved.
    func changeProperties(of id: String, _ change: PropertiesChange) {
        Task {
            await saveOpenNote()
            _ = await perform("The properties of “\(FormatCleanup.displayName(of: id))” could not be changed") { root in
                try NoteProperties.apply(change, toFileAt: root.appendingPathComponent(id), on: Date())
                return Outcome(id: id)
            }
        }
    }

    // MARK: Plumbing

    /// What a piece of file work produced: the note it concerns, and anything the person should be told.
    struct Outcome: Sendable { var id: String; var notice: String? = nil }

    /// Runs file work off the main actor and waits for the index to see it. Returns the note it made, or nil after telling the person
    /// why it could not. `arriving` is given it just before the index that has it is shown (`refreshIndex(arriving:)`).
    private func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome) async -> String? {
        await perform(failure, work: work, arriving: nil)
    }

    private func perform(_ failure: String, work: @escaping @Sendable (URL) throws -> Outcome, arriving: ((String) -> Void)?) async -> String? {
        guard let root = url else { return nil }
        do {
            let outcome = try await Task.detached(priority: .userInitiated) { try work(root) }.value
            await refreshIndex(arriving: arriving.map { arriving in { arriving(outcome.id) } })
            if let message = outcome.notice { notice = [notice, message].compactMap { $0 }.joined(separator: "\n\n") }
            return outcome.id
        } catch {
            notice = "\(failure). \(error.localizedDescription)"
            return nil
        }
    }
}
