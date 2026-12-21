import SwiftUI

/// Something the person is asked before an operation runs.
enum Prompt: Identifiable, Equatable {
    case newFolder(parent: String)
    case rename(id: String)
    case createLinked(name: String, folder: String)

    var id: String {
        switch self {
        case .newFolder(let p): "folder|\(p)"
        case .rename(let id): "rename|\(id)"
        case .createLinked(let n, let f): "link|\(f)|\(n)"
        }
    }
}

/// Everything that changes the vault or moves around it, as the person does it: new notes and folders, rename, trash,
/// pins, links and the daily note. The file work is in Core (`VaultOperations`, `NoteRenamer`); this decides what the
/// app does around it: saving first, refreshing the index, and selecting the result.
extension VaultStore: InboxGuarded {
    func addNotice(_ message: String) { notice = [notice, message].compactMap { $0 }.joined(separator: "\n\n") }

    // MARK: Going to a note

    /// The sidebar was clicked (or moved through with the keys): the place is shown, and a folder opens on the first note of its list, the
    /// first of those pinned if any, or on none if it has none, so that the note beside the list is always one of the list's. The planner folder
    /// opens on the day's note, which its list has first.
    func choose(_ item: SidebarItem?) {
        sidebarSelection = item
        openFirstNote()
    }

    /// The open folder's first note is the open note (see `choose`); nothing changes if what is shown is not a folder.
    func openFirstNote() {
        if case .folder? = sidebarSelection { noteSelection = (dailyNoteListed ?? noteGroups.first?.notes.first)?.id }
    }

    /// Shows a note: clears any search, switches the sidebar to a place where the note is listed, and selects it.
    func open(noteID id: String, heading: String? = nil, focus: Bool = false) {
        guard let note = index.notesByID[id] else { return }
        dismissSearch()
        if !noteGroups.contains(where: { $0.notes.contains { $0.id == id } }) {
            sidebarSelection = SidebarItem(containing: note)
        }
        if noteSelection == id {
            if let heading { editor?.jump(toHeading: heading) }
        } else {
            pendingHeading = heading; focusNextEditor = focus
            noteSelection = id
        }
    }

    /// Enables the note's properties or disables them (`propertiesChange`), from the list's menu: the note is opened, and it is its
    /// editor that makes the change, so that it is one undo step there like the same item of the editor's menu.
    func changeProperties(of id: String) {
        guard let change = propertiesChange(for: id) else { return }
        if noteSelection == id { editor?.change(properties: change); return }
        pendingProperties = change
        open(noteID: id)
        if noteSelection != id { pendingProperties = nil }   // not a note that can be opened
    }

    /// Cleans up the note's formatting (`FormatCleanup`). A note that is open is cleaned in its editor, where it is one undo step and
    /// covers what was typed and not yet saved; any other is cleaned in its file, which is saved only if it is still as it was read.
    /// Said only when the note is left as it was for a reason.
    func cleanUpFormatting(_ id: String) {
        if let open = openEditors.first(where: { $0.noteID == id }) { open.cleanUpFormatting(); return }
        guard let root = vaultURL else { return }
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { try FormatCleanup.cleanUp(fileAt: root.appendingPathComponent(id)) }.value
                await refreshIndex()
                if result == .declined { addNotice(FormatCleanup.declinedNotice(for: id)) }
            } catch { errorMessage = "“\(FormatCleanup.displayName(of: id))” could not be cleaned up. \(error.localizedDescription)" }
        }
    }

    /// What the list's menu can do with the properties of the note, as the note is now: its editor's, if it has one (the main window's or a
    /// note window's), which is current as it is typed in; else the index's, which is as it was last saved.
    func propertiesChange(for id: String) -> PropertiesChange? {
        if let open = openEditors.first(where: { $0.noteID == id }) { return open.propertiesChange }
        return index.texts[id].flatMap { NoteProperties.change(for: $0) }
    }

    // MARK: Feed

    /// The Feed's topics: a tab for each summary note in the feed's folder.
    var feedTopics: [FeedTopic] { Feed.topics(in: index, state: state) }

    // MARK: Goals

    /// What Progress shows now: the progress note and the development plan as the index last read them.
    var goalsContent: GoalsContent { GoalsContent.make(index: index, state: state) }

    /// A `[[link]]` was followed from the note in `fromFolder`.
    func follow(target: String, heading: String?, fromFolder folder: String, noteID source: String) {
        if target.isEmpty {                                           // [[#Heading]]: this note
            if let heading { editor?.jump(toHeading: heading) }
            return
        }
        if EmbedFinder.isAttachment(target, vaultExtensions: index.attachmentExtensions) {
            if case .found(let path) = EmbedResolver.resolve(EmbedRef(raw: target, kind: .wiki), noteFolder: folder, index: index), let root = vaultURL {
                AttachmentOpener.open(root.appendingPathComponent(path))
            } else {
                errorMessage = "“\(target)” was not found in the vault."
            }
            return
        }
        switch index.resolveNote(target, from: folder) {
        case .found(let id): open(noteID: id, heading: heading)
        case .ambiguous(let ids): errorMessage = "More than one note is called “\(target)”: \(ids.joined(separator: ", ")). Use the folder in the link to say which."
        case .missing:
            // a link with a folder in it names that folder (from the vault root); a bare name is made beside the linking note
            var path = target
            while path.hasPrefix("/") { path.removeFirst() }
            if path.lowercased().hasSuffix(".md") { path.removeLast(3) }
            let inFolder = (path as NSString).deletingLastPathComponent
            prompt = .createLinked(name: (path as NSString).lastPathComponent, folder: path.contains("/") ? inFolder : folder)
        }
    }

    // MARK: Creating

    /// The folder new notes go in: the open folder, else the vault root.
    var currentFolder: String { if case .folder(let path) = sidebarSelection { path } else { "" } }

    /// Whether the open folder can have a note or folder made in it (not the inbox's): what a menu item for that is enabled by.
    var canAddHere: Bool { state.inbox.allowsAdding(to: currentFolder) }

    func newNote(title: String = "Untitled", inFolder folder: String? = nil, contents: Data = Data()) {
        let folder = folder ?? currentFolder
        guard permitsAdding(to: folder) else { return }
        Task {
            await Signposts.measuring("note.create") {
                guard let id = await perform("The note could not be created", { root in
                    Outcome(id: try VaultOperations.createNote(titled: title, inFolder: folder, root: root, contents: contents))
                }) else { return }
                open(noteID: id, focus: true)
            }
        }
    }

    func newFolder(named name: String, inFolder parent: String) {
        guard permitsAdding(to: parent) else { return }
        perform("The folder could not be created") { root in
            let path = try VaultOperations.createFolder(named: name, inFolder: parent, root: root)
            // folders show once they hold a note, so a new folder starts with one
            return Outcome(id: try VaultOperations.createNote(titled: "Untitled", inFolder: path, root: root))
        } then: { self.open(noteID: $0, focus: true) }
    }

    func openDailyNote() {
        Task { if let note = await ensureDailyNote() { open(noteID: note.path, focus: note.isNew) } }
    }

    /// What a new daily note starts with: the text of the template note, or nothing where there is none, it is missing or it leads out of the vault.
    func dailyNoteTemplate() -> Data {
        guard let root = vaultURL else { return Data() }
        return state.dailyNote.template.flatMap { path in
            path.split(separator: "/").contains("..") ? nil : try? Data(contentsOf: root.appendingPathComponent(path))
        } ?? Data()
    }

    /// The daily note of `date`: made from the template if it is not there yet (a template that is missing or leads out of the vault
    /// means a blank note). Nil if it could not be made, which the person has been told.
    func ensureDailyNote(for date: Date = Date()) async -> (path: String, isNew: Bool)? {
        guard let root = vaultURL else { return nil }
        let path = state.dailyNotePath(on: date)
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) {
            if index.notesByID[path] == nil { await refreshIndex() }
            return (path, false)
        }
        let template = dailyNoteTemplate()
        let folder = (path as NSString).deletingLastPathComponent, name = DailyNote.name(for: date)
        let made = await perform("Today’s note could not be created") { root in
            do { return Outcome(id: try VaultOperations.createNote(titled: name, inFolder: folder, root: root, contents: template, uniquely: false)) }
            catch OperationError.alreadyExists { return Outcome(id: path) }    // made by someone else a moment ago: that one
        }
        return made.map { ($0, true) }
    }

    /// The development plan the planner keeps in its folder, made empty if there is none (one there is left as it is). Nothing while dailies are not kept.
    func ensurePlannerNotes() async {
        guard let planner = state.plannerFolder, state.developmentPlan(in: index) == nil else { return }
        await createNote(titled: Planner.developmentPlanName, in: planner)
    }

    /// The Scratchpad, at the top of the vault (`Scratchpad`): made empty if there is none, where the one an older version kept in the planner folder is
    /// moved there instead. One that is there is left as it is.
    func ensureScratchpad() async {
        guard Scratchpad.note(in: index) == nil else { return }
        if let planner = state.plannerFolder, let old = Scratchpad.inPlanner(planner, in: index) {
            await relocatingNote(old.id, failure: "The Scratchpad could not be moved", done: "Moved", with: { root, index in try NoteRenamer.moveToTop(old.id, root: root, index: index) }) { _ in }
        } else {
            await createNote(titled: Scratchpad.name, in: "")
        }
    }

    private func createNote(titled title: String, in folder: String) async {
        _ = await perform("“\(title)” could not be created") { root in
            do { return Outcome(id: try VaultOperations.createNote(titled: title, inFolder: folder, root: root, contents: Data(), uniquely: false)) }
            catch OperationError.alreadyExists { return Outcome(id: FolderPath.join(folder, title + ".md")) }      // there already, however the index has it
        }
    }

    // MARK: Changing

    func isPinned(_ id: String) -> Bool { state.pins.contains(id) }

    func togglePin(_ id: String) { updateState { $0.togglePin(id) } }

    func beginNewFolder(in parent: String) {
        guard permitsAdding(to: parent) else { return }
        promptText = ""
        prompt = .newFolder(parent: parent)
    }

    func beginRename(_ id: String) {
        guard let note = index.notesByID[id] else { return }
        promptText = note.title
        prompt = .rename(id: id)
    }

    func trash(_ id: String) {
        let name = (id as NSString).lastPathComponent
        Task {
            await Signposts.measuring("note.trash") {
                await saveOpenEditors()          // keeps the edits of the note being trashed, so “Put Back” brings them too
                guard await perform("“\(name)” could not be moved to the Trash", { root in
                    try VaultOperations.trash(id, root: root)
                    return Outcome(id: id)
                }) != nil else { return }
                updateState { $0.removed(id) }
                moveWindows { $0 == id ? nil : $0 }
                if noteSelection == id { noteSelection = nil }
            }
        }
    }

    /// Moves the folder, with everything in it, to the Trash, after the open notes are saved (so “Put Back” brings their edits too). What the vault's
    /// settings hold for it goes (`VaultState.removedFolder`), and so do the windows and the selection that were in it; the sidebar leaves the folder
    /// by itself when the scan shows it gone (`selectionAfterScan`). Nothing happens while a folder is being moved.
    func trashFolder(_ folder: String) {
        guard pendingFolderMove == nil, permitsChanging(folder) else { return }
        let name = FolderPath.name(of: folder)
        Task {
            await saveOpenEditors()
            perform("“\(name)” could not be moved to the Trash") { root in
                try VaultOperations.trashFolder(folder, root: root)
                return Outcome(id: folder)
            } then: { _ in
                self.updateState { $0.removedFolder(folder) }
                self.moveWindows { FolderPath.isWithin($0, folder: folder) ? nil : $0 }
                if let note = self.noteSelection, FolderPath.isWithin(note, folder: folder) { self.noteSelection = nil }
            }
        }
    }

    func rename(_ id: String, to title: String) {
        relocateNote(id, failure: "The note could not be renamed", done: "Renamed", with: { root, index in try NoteRenamer.rename(id, to: title, root: root, index: index) }) { newID in
            if self.noteSelection == id || self.noteSelection == nil { self.open(noteID: newID) }      // it is shown where it is now, wherever that is listed
        }
    }

    /// Moves the note into `folder` (never the top of the vault), and keeps the links to it working. Nothing happens where it already is. A note
    /// that is open and leaves the list that is shown is closed, as a trashed one is, and the list stays where it is (to move the notes of a folder one
    /// after another); one that is still in the list (All Notes, a tag) stays open.
    func moveNote(_ id: String, into folder: String) {
        guard let note = index.notesByID[id], note.folder != folder, !folder.isEmpty, permitsAdding(to: folder) else { return }
        let wasOpen = noteSelection == id      // asked now: by the time it is moved, the scan has already left a note that is gone from its place
        relocateNote(id, failure: "The note could not be moved", done: "Moved", with: { root, index in try NoteRenamer.move(id, into: folder, root: root, index: index) }) { newID in
            guard wasOpen, self.noteSelection == nil || self.noteSelection == id else { return }      // not if another note was chosen meanwhile
            self.noteSelection = self.noteGroups.contains { $0.notes.contains { $0.id == newID } } ? newID : nil
        }
    }

    /// What it takes to rename a note or move it, whichever way (`work` does it, and the links to it): every open editor saved first, then what the
    /// vault's settings hold for the note moved with it and its window following it; `selecting` is then to say what is selected (given its new id).
    private func relocateNote(_ id: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> RenameResult,
                              selecting: @escaping (String) -> Void) {
        Task { await relocatingNote(id, failure: failure, done: done, with: work, selecting: selecting) }
    }

    private func relocatingNote(_ id: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> RenameResult,
                                selecting: @escaping (String) -> Void) async {
        await Signposts.measuring("note.relocate", done) {
            await saveOpenEditors()          // this note, or one whose links are about to be rewritten
            await refreshIndex()             // so every note that links here, as of now, is updated
            let before = index
            let newID = await perform(failure) { root in
                let result = try work(root, before)
                return Outcome(id: result.newID, notice: linkUpdateNotice(done: done, skipped: result.skipped, skippedContentCount: before.skippedContentCount))
            }
            guard let newID else { return }
            updateState { $0.renamed(id, to: newID) }
            moveWindows { $0 == id ? newID : $0 }
            selecting(newID)
        }
    }

    /// A folder dragged into another folder (`parent`, `""` for the top level), with everything in it. `placement` is where
    /// it was dropped among that folder's subfolders (`names` as shown, `index` the slot), when it was dropped between them.
    /// Returns whether it was taken up: not when the folder is already there (dropping on its own level is a reorder), would
    /// go inside itself, or another move is still being made.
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
        guard FolderPath.canMove(folder, into: parent), pendingFolderMove == nil, permitsChanging(folder), permitsAdding(to: parent) else { return false }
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

    /// The notes of `folder` moved into `target`, a folder that is there already (see `FolderMover.merge`), and `folder` removed when that leaves
    /// nothing in it. What the vault's settings hold for the notes follows them, and so do their windows and the selection. Returns the notes
    /// that were left behind (ids as they were), for the caller to say.
    func mergingFolder(_ folder: String, into target: String, blank: Data?) async -> [String] {
        await saveOpenEditors()
        await refreshIndex()
        let before = index
        var moved: [String: String] = [:], left: [String] = []
        _ = await perform("The folder could not be merged", work: { root in
            let result = try FolderMover.merge(folder, into: target, blank: blank, root: root, index: before)
            return Outcome(id: folder, notice: linkUpdateNotice(done: "Moved", skipped: result.skipped, skippedContentCount: before.skippedContentCount),
                           moves: result.moves, left: result.left, folderIsGone: result.isEmptied)
        }, arriving: { outcome in
            moved = outcome.moves
            left = outcome.left
            self.updateState { state in
                for (old, new) in outcome.moves { state.renamed(old, to: new) }
                if outcome.folderIsGone { state.removedFolder(folder) }
            }
            if let note = self.noteSelection, let new = outcome.moves[note] { self.noteSelection = new }
        })
        if !moved.isEmpty { moveWindows { moved[$0] ?? $0 } }
        return left
    }

    /// The folder's name is edited in the sidebar, where its row has the field.
    func beginRenameFolder(_ folder: String) { if permitsChanging(folder) { renamingFolder = folder } }

    /// A folder renamed to `name`, with everything in it, links to its notes made to say so: the sidebar shows the new name at once, in the
    /// folder's place, while the disk catches up. Nothing happens if the name is as it was, or empty.
    func renameFolder(_ folder: String, to name: String) {
        renamingFolder = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != FolderPath.name(of: folder), pendingFolderMove == nil, permitsChanging(folder) else { return }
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

    /// What it takes to put `folder` somewhere else on disk, whichever way (`work` does it, and the links to its notes), while
    /// `pendingFolderMove` shows it there: the open notes saved first; then, in the one step that shows the vault as it is now, the settings that
    /// name it (`update` is given its new path) and the selection follow it and the pending move ends, so the sidebar never shows the folder gone
    /// from where it was before it is shown where it is. Scans the watcher asks for meanwhile wait until then (`reload`).
    private func relocate(_ folder: String, failure: String, done: String, with work: @escaping @Sendable (URL, VaultIndex) throws -> FolderMoveResult,
                          update: @escaping (inout VaultState, String) -> Void) async {
        defer { endFolderMove() }
        let selectedFolder = sidebarSelection, selectedNote = noteSelection
        await saveOpenEditors()          // the open notes, which may move or have their links rewritten
        await refreshIndex()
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
        if let newPath { moveWindows { FolderPath.afterMoving($0, from: folder, to: newPath) } }
    }

    /// The folder is where it is going, or is not going: what the watcher saw meanwhile is scanned now.
    private func endFolderMove() {
        pendingFolderMove = nil
        if reloadsAfterFolderMove { reloadsAfterFolderMove = false; reload() }
    }

    // MARK: Prompts

    /// Runs the confirmed prompt with the text the person typed.
    func submit(_ confirmed: Prompt) {
        let text = promptText
        prompt = nil
        switch confirmed {
        case .newFolder(let parent): newFolder(named: text, inFolder: parent)
        case .rename(let id): rename(id, to: text)
        case .createLinked(let name, let folder): newNote(title: name, inFolder: folder)
        }
    }

    // MARK: Plumbing

    /// What a piece of file work produced: the note it concerns, and anything the person should be told. Work that moves notes about says which
    /// (`moves`, old id to new), which it left where they were (`left`) and whether it removed the folder they were in.
    struct Outcome: Sendable { var id: String; var notice: String? = nil; var moves: [String: String] = [:]; var left: [String] = []; var folderIsGone = false }

    /// Runs file work off the main actor and waits for the index to see it. Returns the note or folder it made, or nil after telling the
    /// person why it could not. `arriving` is given what it produced just before the index that has it is shown (`refreshIndex(arriving:)`).
    private func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome) async -> String? {
        await perform(failure, work: work, arriving: nil)
    }

    private func perform(_ failure: String, work: @escaping @Sendable (URL) throws -> Outcome, arriving: ((Outcome) -> Void)?) async -> String? {
        guard let root = vaultURL else { return nil }
        do {
            let outcome = try await Task.detached(priority: .userInitiated) { try work(root) }.value
            await refreshIndex(arriving: arriving.map { arriving in { arriving(outcome) } })
            if let notice = outcome.notice { addNotice(notice) }
            return outcome.id
        } catch {
            errorMessage = "\(failure). \(error.localizedDescription)"
            return nil
        }
    }

    /// `perform`, continuing with the result in the background.
    private func perform(_ failure: String, _ work: @escaping @Sendable (URL) throws -> Outcome, then next: @escaping (String) -> Void) {
        Task { if let id = await perform(failure, work) { next(id) } }
    }
}

/// A folder move that has been asked for and is being carried out.
struct PendingFolderMove: Equatable {
    struct Placement: Equatable { let names: [String]; let index: Int }
    let folder: String
    let parent: String
    /// The name it will have: its own, or the new one of a rename.
    let name: String
    let placement: Placement?
    var newPath: String { FolderPath.join(parent, name) }
    /// A rename: the folder stays in its parent, under another name.
    var isRename: Bool { parent == FolderPath.parent(of: folder) }
}
