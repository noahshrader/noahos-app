import Foundation

/// What changes the vault from the phone, as the person does it: a new note or folder, renaming or deleting a note. The file
/// work is Core's (`VaultOperations`, `NoteRenamer`: the same tested code as the Mac); this decides what the app does around it: saving
/// what is typed first, reading the vault again, and showing the result. A rename moves what the vault's settings (`.noahos/state.json`)
/// hold for the note (its pin, its folds, the note Goals reads) with it, in a write to the file as it is now (`VaultStateFile.update`).
extension PhoneVault {
    /// The folder new notes go in: the open folder, else the vault root.
    var currentFolder: String { if case .folder(let path) = sidebarSelection { path } else { "" } }

    /// A note with no text, named Untitled, in `folder`; it opens with the caret in it.
    func newNote(inFolder folder: String? = nil) {
        let folder = folder ?? currentFolder
        Task {
            guard let id = await perform("The note could not be created", { root in
                Outcome(id: try VaultOperations.createNote(titled: "Untitled", inFolder: folder, root: root))
            }) else { return }
            openToWrite(id)
        }
    }

    /// A folder, which starts with a note, since folders show once they hold one (as on the Mac).
    func newFolder(named name: String, inFolder parent: String) {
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
            await saveOpenNote()
            guard await perform("The note could not be deleted", { root in
                try VaultOperations.trash(id, root: root)
                _ = try? VaultStateFile.update(in: root) { $0.removed(id) }     // a pin that names nothing is of no use; if it cannot be taken out, it stays
                return Outcome(id: id)
            }) != nil else { return }
            if noteSelection == id { noteSelection = nil }
        }
    }

    /// Renames the note, and keeps the links to it working. The title is checked as any rename is.
    func rename(_ id: String, to title: String) {
        Task {
            await saveOpenNote()             // this note, or one whose links are about to be rewritten
            await refreshIndex()             // so every note that links here, as of now, is updated
            let before = index
            guard let newID = await perform("The note could not be renamed", { root in
                let result = try NoteRenamer.rename(id, to: title, root: root, index: before)
                var notices = [linkUpdateNotice(done: "Renamed", skipped: result.skipped, skippedContentCount: before.skippedContentCount)]
                do { try VaultStateFile.update(in: root) { $0.renamed(id, to: result.newID) } }
                catch { notices.append("Renamed, but its pin and folds could not be moved to the new name: \(error.localizedDescription)") }
                let message = notices.compactMap { $0 }.joined(separator: "\n\n")
                return Outcome(id: result.newID, notice: message.isEmpty ? nil : message)
            }) else { return }
            if noteSelection == id || noteSelection == nil { noteSelection = newID }
        }
    }

    // MARK: Plumbing

    /// What a piece of file work produced: the note it concerns, and anything the person should be told.
    struct Outcome: Sendable { var id: String; var notice: String? = nil }

    /// Runs file work off the main actor and waits for the index to see it. Returns the note it made, or nil after telling the person
    /// why it could not.
    private func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome) async -> String? {
        guard let root = url else { return nil }
        do {
            let outcome = try await Task.detached(priority: .userInitiated) { try work(root) }.value
            await refreshIndex()
            if let message = outcome.notice { notice = [notice, message].compactMap { $0 }.joined(separator: "\n\n") }
            return outcome.id
        } catch {
            notice = "\(failure). \(error.localizedDescription)"
            return nil
        }
    }
}
