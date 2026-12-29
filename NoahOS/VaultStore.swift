import SwiftUI
import Observation

/// The pages that can take the note's place: the planner's Timeline, and Home, which takes the note list's place as well (one page where the two columns are).
enum PanelPage { case timeline, home }

/// The Mac's vault: `VaultCore` with the main window's editor and the windows of notes, the planner's views, the questions the sidebar and the list ask, and where the person
/// was when they left.
@MainActor @Observable final class VaultStore: VaultCore {
    var isPickingFolder = false
    #if DEBUG
    /// Debug builds: every value `noteSelection` is given while this is not nil, in order (the sequence scenarios ask what it passed through).
    @ObservationIgnored var debugSelectionTrail: [String?]?
    #endif
    /// A page shown in the note's place (`toggleTimeline`, `showHome`): no note is selected while it is, and choosing a note or a folder ends it.
    private(set) var page: PanelPage?
    var isTimelineShown: Bool { page == .timeline }
    var isHomeShown: Bool { page == .home }
    /// The open note's editor. Lives here, not in a view, so unsaved edits survive the note disappearing from the list.
    private(set) var editor: NoteEditor?
    /// The notes open in windows of their own, by the window's token. Changed only by `VaultStore+Windows`, which is in another file.
    /// Kept with where the person was, so that the windows come back after a launch (`restoreWindow`).
    var windowEditors: [UUID: NoteEditor] = [:] { didSet { rememberPlace() } }
    /// The notes that were open in windows when the person last left this vault, by token, until each is given back its window (`reopenWindows`) or the window macOS brought back for it asks for it (`restoreWindow`).
    @ObservationIgnored var windowsToRestore: [UUID: String] = [:]
    /// Something to ask the person (a name, or a yes/no); see `VaultStore+Operations`.
    var prompt: Prompt?
    var promptText = ""
    /// Whether the search overlay is showing.
    private(set) var isSearchPresented = false

    @ObservationIgnored private let rememberPlaceDebounce = Debouncer()
    @ObservationIgnored private var placeIsUnsaved = false
    /// Set when a vault is opened, cleared when it is first shown (from its snapshot or its first scan), which picks where the person was,
    /// or else the first folder, once there is a tree to pick from.
    @ObservationIgnored private var selectsFirstFolderOnLoad = false
    /// Where the person was when they last left this vault, until it has been shown.
    @ObservationIgnored private var restoredPlace: LastPlace?
    /// Set when a vault is opened, cleared when its first scan is shown, which is when it is known whether it has a Scratchpad (`ensureScratchpad`).
    @ObservationIgnored private var keepsScratchpadAfterScan = false
    /// The folders opened from one another's lists to get to the open one, which the list's back button goes back through (`openChildFolder`, `goBackInFolders`).
    var folderTrail = FolderTrail()
    /// The folder whose name is being edited in the sidebar, by path (`beginRenameFolder`).
    var renamingFolder: String?
    /// The folder a new folder is being named in, by path (`beginNewFolder`): its row is first among that folder's folders, in the sidebar.
    var newFolderParent: String?
    /// The folder the person has asked to delete, by path, and has not yet answered the question about.
    var folderToDelete: String?
    /// Set just before selecting a note: what its editor should do once the text is shown.
    @ObservationIgnored var pendingHeading: String?
    @ObservationIgnored var focusNextEditor = false
    @ObservationIgnored var pendingProperties: PropertiesChange?
    /// A bookmark keeps the access it was created with. The key says "readWrite" because the app once asked for read-only access, under "vaultBookmark".
    override var bookmarkKey: String { "vaultBookmark.readWrite" }

    init() {
        super.init(setsAsideUnreadable: true, place: .allNotes)
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openEditors.forEach { $0.flush() }; self?.settings.flush(); self?.saveLastPlace(); self?.snapshots.flush() }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let store = self { Task { await store.saveOpenNotes() }; store.saveLastPlace(); store.snapshots.flush() } }   // leaving for another app: persist now
        }
        center.addObserver(forName: PlatformApp.didBecomeActive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.openEditors.forEach { editor in Task { await editor.diskMayHaveChanged() } }
                self?.settings.refresh()          // another device may have changed them while this app was in the background
            }
        }
        #if DEBUG
        if openDebugLaunchVault() { runDebugScenarioIfRequested(); return }
        #endif
        restore()
    }

    // MARK: Opening a vault

    override var accessNotGrantedMessage: String? { "macOS did not grant access to that folder." }

    private func restore() {
        guard let (url, started) = remembered() else { return }
        guard started else { errorMessage = "macOS did not grant access to the saved vault folder."; return }
        open(url, scopeStarted: true)
    }

    override func open(_ url: URL, scopeStarted: Bool = false, remembering: Bool = true) {
        let interval = Signposts.begin("vault.open")
        defer { interval.end() }
        saveLastPlace()                                  // of the old vault
        openEditors.forEach { $0.flush() }               // while the old vault is still accessible
        closeAllWindows()
        beginOpening(url, scopeStarted: scopeStarted, remembering: remembering)
        restoredPlace = remembering ? LastPlace.load(for: url) : nil
        windowsToRestore = restoredPlace?.windows ?? [:]
        selectsFirstFolderOnLoad = true                  // until the vault is shown: the places chosen on the way are not where the person was
        keepsScratchpadAfterScan = true
        renamingFolder = nil
        newFolderParent = nil
        dismissSearch()
        sidebarSelection = .allNotes
        noteSelection = nil
        if remembering { startFirstScan() } else { reload() }      // what it had when it was last scanned is shown until it is scanned again
        startWatching()
    }

    /// Makes `result` what the lists show, and, the first time a vault is shown, puts the person where they were (the folder, and the note
    /// open in it), or in the first folder with its first note open, as a click on it would, and shows Home over it.
    override func showScanned(_ result: VaultIndex) {
        adopt(result)
        // a note that vanished from disk closes, unless its editor still holds unsaved edits the user must decide about
        if let sel = noteSelection, result.notesByID[sel] == nil, !(editor?.noteID == sel && editor?.isDirty == true) { noteSelection = nil }
        let firstShown = selectsFirstFolderOnLoad
        let askedForNote = firstShown && noteSelection != nil   // a note the launch was asked to open, which opens in Home's place
        let shown = selectionAfterScan(result)
        let moved = shown != sidebarSelection
        if moved { sidebarSelection = shown } else { refreshList() }
        if noteSelection == nil {
            if firstShown, let note = restoredPlace?.note, result.notes(in: shown ?? .allNotes).contains(where: { $0.id == note }) { noteSelection = note }
            else if moved { openFirstNote() }
        }
        if firstShown {
            if !askedForNote { page = .home }      // the app opens on Home, with the place it was in kept behind it (a click on a folder or a note shows it): not `showHome`, which would let go of the note
            restoredPlace = nil; rememberPlace()
        }
    }

    /// Where the sidebar should be once `result` is in: where the person was, or else the first folder, for a vault that was just
    /// opened; the first folder when the folder or tag being shown no longer exists; and otherwise where it is.
    private func selectionAfterScan(_ result: VaultIndex) -> SidebarItem? {
        if selectsFirstFolderOnLoad {
            selectsFirstFolderOnLoad = false
            if let place = restoredPlace?.sidebar, place.isAvailable(in: result, inbox: state.inbox) { return place }
            if let first = firstFolderItem { return first }
        }
        switch sidebarSelection {
        case let place? where place != .allNotes: return place.isAvailable(in: result, inbox: state.inbox) ? place : firstFolderItem ?? .allNotes
        default: return sidebarSelection
        }
    }

    override func scanShown(attachmentsChanged: Bool) {
        if keepsScratchpadAfterScan { keepsScratchpadAfterScan = false; Task { await ensureScratchpad() } }
        if attachmentsChanged { openEditors.forEach { $0.embedsChanged() } }
    }

    override func sidebarSelectionChanged() {
        if case .folder(let path)? = sidebarSelection { updateState { $0.expandAncestors(of: path) } }      // its row is shown in the sidebar's tree
        page = nil
        folderTrail.placeChanged(to: sidebarSelection)
        Signposts.measure("folder.switch") { refreshList() }
        rememberPlace()
    }

    override func noteSelectionChanged(from old: String?) {
        #if DEBUG
        if debugSelectionTrail != nil { debugSelectionTrail?.append(noteSelection) }
        #endif
        if noteSelection != old { openEditor() }
        if let old, old != noteSelection { discardIfBlank(old) }
        if noteSelection != nil { page = nil }      // a note chosen is read in place of it
        rememberPlace()
    }

    /// Where the person is (and which notes are in windows) is kept for the next launch once they have stayed a moment: moving down a list with the arrow keys is not a write each.
    private func rememberPlace() {
        guard remembers, !selectsFirstFolderOnLoad else { return }
        placeIsUnsaved = true
        rememberPlaceDebounce.schedule(after: .seconds(1)) { [self] in saveLastPlace() }
    }

    /// Keeps where the person is, if it has not been kept yet (leaving the app, or the vault).
    func saveLastPlace() {
        rememberPlaceDebounce.cancel()
        guard placeIsUnsaved else { return }
        placeIsUnsaved = false
        guard remembers, !selectsFirstFolderOnLoad, let root = vaultURL else { return }
        LastPlace(sidebar: sidebarSelection, note: noteSelection, windows: windowEditors.mapValues(\.noteID)).save(for: root)
    }

    // MARK: What the lists show

    var noteCount: Int { noteGroups.reduce(0) { $0 + $1.notes.count } }

    /// True when the list already shows a single folder, so rows needn't repeat the folder name.
    var isFolderView: Bool { if case .folder = sidebarSelection { true } else { false } }

    private func openEditor() {
        if let id = noteSelection, editor?.noteID == id { return }      // the open note was renamed or moved: this is its own editor, under its new name
        Signposts.measure("note.switch") {
            editor?.close()                                  // switching notes saves; it never discards
            guard let id = noteSelection else { editor = nil; return }
            editor = makeEditor(for: id, heading: pendingHeading, focus: focusNextEditor, properties: pendingProperties)
            pendingHeading = nil; focusNextEditor = false; pendingProperties = nil
        }
    }

    /// A loading editor for the note `id`, wired to this vault: its links, folds, embedded files and notices.
    func makeEditor(for id: String, heading: String? = nil, focus: Bool = false, properties: PropertiesChange? = nil) -> NoteEditor? {
        guard let root = vaultURL else { return nil }
        let editor = NoteEditor(
            noteID: id, url: root.appendingPathComponent(id), heading: heading, focus: focus, properties: properties,
            folds: state.foldedHeadings(in: id),
            foldsChanged: { [weak self] id, keys in self?.setFolds(keys, in: id) },
            notify: { [weak self] message in self?.addNotice(message) },
            saved: { [weak self] id in self?.reconcile([id]) },      // the index takes up what was written, without a scan
            edited: { [weak self] id in self?.noteWasEdited(id) },
            followLink: { [weak self] id, target, heading in self?.followLink(target: target, heading: heading, fromFolder: FolderPath.parent(of: id)) })
        // where its files are is asked of the editor each time, for the folder it is in now
        editor.embeds = EmbedSource(root: root, locate: { [weak self, weak editor] ref in
            guard let self, let editor else { return nil }
            return EmbedResolver.locate(ref, noteFolder: editor.folder, index: self.index)
        }, filesAdded: { [weak self] in self?.reload() })
        editor.exportPDFAsked = { [weak self, weak editor] in if let id = editor?.noteID { self?.exportPDF(of: id) } }
        // a note being made has no file yet: `noteWasMade` loads it when it has
        if !notesBeingMade.contains(id) { editor.load(seededWith: index.texts[id]) }
        editor.focusesTitleOnLoad = blankNotes.contains(id)
        return editor
    }

    // MARK: Sorting, pins and search

    var sort: NoteSort {
        get { sort(for: sidebarSelection) }
        set { setSort(newValue, for: sidebarSelection) }
    }

    /// The folders directly in the open folder: none for All Notes or a tag.
    var childFolders: [FolderNode] { folderTree.children(of: sidebarSelection) }
    /// Whether the open folder is the planner folder: its list has the cards above it, and its header the Timeline of its pictures.
    var isPlannerOpen: Bool { state.isPlanner(sidebarSelection) }
    /// Whether the open folder is the planner folder or one inside it, whose lists have the planner's days (`PlannerDays`).
    var isInPlanner: Bool { state.isInPlanner(sidebarSelection) }
    /// Whether the open folder is one inside the planner folder (a year): which the sidebar, where the planner is one row that does not open out, shows by the planner's row in the grey
    /// of a selection that is not the list's own (`FolderItem`).
    var isInsidePlanner: Bool { isInPlanner && !isPlannerOpen }

    /// What the Timeline is made of, once there is a vault and a planner folder.
    var timelineSource: TimelineSource? { TimelineSource(root: vaultURL, index: index, state: state) }

    /// Shows the Timeline in the note's place, or goes back to the folder's first note. The list selects nothing while it is shown, so that a click on the
    /// note it had selected is a choice again.
    func toggleTimeline() {
        if isTimelineShown {
            page = nil
            openFirstNote()
        } else {
            show(.timeline)
        }
    }

    /// Home was chosen in the sidebar: its page takes the place of the note list and the note, and nothing of the sidebar's folders is selected.
    func showHome() { show(.home) }

    private func show(_ view: PanelPage) {
        noteSelection = nil
        page = view
    }


    /// Whether the open folder's child folders are hidden, which is its own choice (Hide Folders in the list's menu), and hides or shows them again.
    var childFoldersHidden: Bool { hiddenChildFolders.isCollapsed(key: ChildFolders.key(in: sidebarSelection)) }
    func toggleChildFolders() { hiddenChildFolders.toggle(key: ChildFolders.key(in: sidebarSelection)) }

    func presentSearch() { isSearchPresented = true }

    func dismissSearch() { isSearchPresented = false; searchText = "" }

    /// Where the app starts, and where it falls back to when the place being shown goes away: the first folder as the sidebar
    /// lists it. (The list of every note is still the fallback for a vault with no folders.)
    var firstFolderItem: SidebarItem? { folderTree.first.map { .folder($0.id) } }

    /// Whether a folder is open in the sidebar. A folder being moved keeps its openness at its new path at once, as the tree does.
    func isFolderExpanded(_ path: String) -> Bool {
        guard let move = pendingFolderMove, !move.isRename else { return state.isExpanded(path) }
        var shown = state
        shown.movedFolder(from: move.folder, to: move.newPath)
        return shown.isExpanded(path)
    }

    func setFolderExpanded(_ path: String, _ expanded: Bool) {
        guard isFolderExpanded(path) != expanded else { return }
        updateState { $0.setExpanded(path, expanded) }
    }

    func moveFolders(in parent: String, names: [String], from source: IndexSet, to destination: Int) {
        updateState { $0.moveFolders(in: parent, names: names, from: source, to: destination) }
    }


    // MARK: The shell's part of what the core does

    override func open(noteID id: String, heading: String? = nil, focus: Bool = false, inPlace: Bool = false) {
        guard let note = index.notesByID[id] else { return }
        dismissSearch()
        if !inPlace, !noteGroups.contains(where: { $0.notes.contains { $0.id == id } }) {
            sidebarSelection = SidebarItem(containing: note)
        }
        if noteSelection == id {
            if let heading { editor?.jump(toHeading: heading) }
        } else {
            pendingHeading = heading; focusNextEditor = focus
            noteSelection = id
        }
    }

    override func openSessions(of id: String) -> [NoteFileSession] { openEditors.filter { $0.noteID == id }.map(\.file) }

    /// Writes what is typed, in the notes about to move or go (`held`: where their files still are) and in the others, which links are about to be rewritten in.
    override func saveOpenNotes(held: [NoteFileSession] = []) async {
        for session in held { await session.saveBeforeMove() }
        for editor in openEditors where !held.contains(where: { $0 === editor.file }) { await editor.save() }
    }

    override func openNotesMoved(_ moves: [String: String]) {
        for editor in openEditors { if let new = moves[editor.noteID] { editor.beginMove(to: new) } }
        super.openNotesMoved(moves)
    }

    override func openNotesLeft(_ ids: Set<String>, neighbour: String?) {
        for (window, editor) in windowEditors where ids.contains(editor.noteID) { windowEditors[window] = nil }
        super.openNotesLeft(ids, neighbour: neighbour)
    }

    override func noteWasMade(_ id: String) { openEditors.filter { $0.noteID == id }.forEach { $0.load() } }

    override func relocateOpenNotes(_ newID: @escaping (String) -> String?) { moveWindows(newID) }

    override func folderRenameAsked(_ folder: String) { renamingFolder = nil }

    /// A link to a note that is not there: the person is asked whether to make it. A link with a folder in it names that folder (from the vault root); a bare name is made
    /// beside the linking note.
    override func linkTargetMissing(_ target: String, fromFolder folder: String) {
        var path = target
        while path.hasPrefix("/") { path.removeFirst() }
        path = NotePath.withoutSuffix(path)
        prompt = .createLinked(name: FolderPath.name(of: path), folder: path.contains("/") ? FolderPath.parent(of: path) : folder)
    }

    /// What the list's menu can do with the properties of the note, as the note is now: its editor's, if it has one (the main window's or a note window's), which is current
    /// as it is typed in; else the index's, which is as it was last saved.
    override func propertiesChange(for id: String) -> PropertiesChange? {
        if let open = openEditors.first(where: { $0.noteID == id }) { return open.propertiesChange }
        return super.propertiesChange(for: id)
    }

    /// A note that is open is cleaned in its editor, where it is one undo step and covers what was typed and not yet saved; any other in its file (`VaultCore`).
    override func cleanUpFormatting(_ id: String) {
        if let open = openEditors.first(where: { $0.noteID == id }) { open.cleanUpFormatting(); return }
        super.cleanUpFormatting(id)
    }

}
