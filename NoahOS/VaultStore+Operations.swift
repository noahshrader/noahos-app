import SwiftUI

/// Something the person is asked before an operation runs.
enum Prompt: Identifiable, Equatable {
    case rename(id: String)
    case createLinked(name: String, folder: String)

    var id: String {
        switch self {
        case .rename(let id): "rename|\(id)"
        case .createLinked(let n, let f): "link|\(f)|\(n)"
        }
    }
}

/// What the Mac does around what changes the vault, on top of `VaultCore`'s (the operations on notes and folders): going to a note, following a link, the daily note, the
/// Scratchpad and the planner's notes, merging folders, and the questions the sidebar and the list ask before an operation runs.
extension VaultStore {
    // MARK: Going to a note

    /// The sidebar was clicked (or moved through with the keys): the place is shown, and a folder opens on the first note of its list, the
    /// first of those pinned if any, or on none if it has none, so that the note beside the list is always one of the list's. The planner folder
    /// opens on the day's note, which is the first card above its list.
    func choose(_ item: SidebarItem?) {
        sidebarSelection = item
        openFirstNote()
    }

    /// A folder listed under the open folder's notes was clicked: it opens as a sidebar click opens it, with the way back to the folder it was opened from.
    func openChildFolder(_ path: String) {
        if let from = sidebarSelection { folderTrail.open(from: from, to: .folder(path)) }
        choose(.folder(path))
    }

    /// Where the list's back button goes: the place the open one was opened from, if it is still in the vault.
    var folderBackTarget: SidebarItem? { folderTrail.previous.flatMap { $0.isAvailable(in: index, inbox: state.inbox) ? $0 : nil } }

    /// The list's back button: one step back through the folders opened from one another.
    func goBackInFolders() {
        if let place = folderTrail.goBack() { choose(place) }
    }

    /// The open folder's first note is the open note (see `choose`); nothing changes if what is shown is not a folder.
    func openFirstNote() {
        if case .folder? = sidebarSelection { noteSelection = ((isPlannerOpen ? state.daysNote(in: index) : nil) ?? noteGroups.first?.notes.first)?.id }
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

    /// A `[[link]]` was followed from the note in `fromFolder`.
    func followLink(target: String, heading: String?, fromFolder folder: String) {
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
        follow(target: target, heading: heading, fromFolder: folder)
    }

    // MARK: Creating

    /// Whether the open folder can have a note or folder made in it (not the inbox's): what a menu item for that is enabled by.
    var canAddHere: Bool { state.inbox.allowsAdding(to: currentFolder) }
    /// Whether a folder may be added at the top of the vault, where the New Folder buttons add one.
    var canAddFolder: Bool { state.inbox.allowsAdding(to: "") }

    func openDailyNote(on date: Date = Date(), inPlace: Bool = false) {
        Task { if let note = await ensureDailyNote(for: date) { open(noteID: note.path, focus: note.isNew, inPlace: inPlace) } }
    }

    /// What a new daily note starts with: the text of the template note, or nothing where there is none, it is missing or it leads out of the vault.
    func dailyNoteTemplate() async -> Data {
        guard let root = vaultURL else { return Data() }
        let path = state.dailyNote.template
        return await offMain { DailyNote.template(at: path, in: root) }
    }

    /// The daily note of `date`: the one it has (`DailyNote.note`), or one made from the template, in the year's folder (made too, where it is not there yet), if it has none (a template
    /// that is missing or leads out of the vault means a blank note). Nil if it could not be made, which the person has been told.
    func ensureDailyNote(for date: Date = Date()) async -> (path: String, isNew: Bool)? {
        guard let root = vaultURL else { return nil }
        if let note = DailyNote.note(on: DailyNote.day(for: date), planner: state.goals.plannerFolder, in: index) { return (note.id, false) }
        let path = state.dailyNotePath(on: date)
        let isThere = await offMain { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
        if isThere {
            if index.notesByID[path] == nil { await refreshIndex() }
            return (path, false)
        }
        let template = await dailyNoteTemplate()
        let folder = FolderPath.parent(of: path), name = DailyNote.name(for: date)
        let made = await perform("“\(name)” could not be created") { root in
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

    /// The Scratchpad, at the top of the vault (`Scratchpad`): made empty if there is none. One that is there is left as it is.
    func ensureScratchpad() async {
        guard Scratchpad.note(in: index) == nil else { return }
        await createNote(titled: Scratchpad.name, in: "")
    }

    private func createNote(titled title: String, in folder: String) async {
        _ = await perform("“\(title)” could not be created") { root in
            do { return Outcome(id: try VaultOperations.createNote(titled: title, inFolder: folder, root: root, contents: Data(), uniquely: false)) }
            catch OperationError.alreadyExists { return Outcome(id: NotePath.id(folder: folder, title: title)) }      // there already, however the index has it
        }
    }

    // MARK: Changing

    /// A folder is named in the sidebar, in a row at the top of `parent`'s folders (`finishNewFolder`), the top of the vault unless a folder's own menu asks for one in it: the
    /// parent is opened out, and the sidebar shown, where it is not.
    func beginNewFolder(in parent: String = "") {
        guard permitsAdding(to: parent) else { return }
        if !parent.isEmpty { setFolderExpanded(parent, true) }
        WindowLayout.showSidebar()
        newFolderParent = parent
    }

    /// The new folder's row was left: the folder is made with the name typed, and not at all where there is none.
    func finishNewFolder(named name: String) {
        guard let parent = newFolderParent else { return }
        newFolderParent = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { newFolder(named: name, inFolder: parent) }
    }

    func beginRename(_ id: String) {
        guard let note = index.notesByID[id] else { return }
        promptText = note.title
        prompt = .rename(id: id)
    }

    /// The notes of `folder` moved into `target`, a folder that is there already (see `FolderMover.merge`), and `folder` removed when that leaves
    /// nothing in it. What the vault's settings hold for the notes follows them, and so do their windows and the selection. Returns the notes
    /// that were left behind (ids as they were), for the caller to say.
    func mergingFolder(_ folder: String, into target: String, blank: Data?) async -> [String] {
        await noteOperations.settled()
        let epoch = noteOperations.epoch
        await saveOpenNotes()
        await refreshIndex()
        guard noteOperations.isCurrent(epoch) else { return [] }      // another vault is open now: its folders are not these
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
        if !moved.isEmpty { relocateOpenNotes { moved[$0] ?? $0 } }
        return left
    }

    /// The folder's name is edited in the sidebar, where its row has the field.
    func beginRenameFolder(_ folder: String) { if permitsChanging(folder) { renamingFolder = folder } }

    // MARK: Prompts

    /// Runs the confirmed prompt with the text the person typed.
    func submit(_ confirmed: Prompt) {
        let text = promptText
        prompt = nil
        switch confirmed {
        case .rename(let id): rename(id, to: text)
        case .createLinked(let name, let folder): newNote(title: name, inFolder: folder)
        }
    }
}
