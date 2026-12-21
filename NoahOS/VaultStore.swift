import SwiftUI
import Observation

/// The views of the planner that can take the note's place.
enum PlannerView { case timeline, progress }

@MainActor @Observable final class VaultStore {
    private(set) var vaultURL: URL?
    private(set) var index = VaultIndex.empty
    private(set) var isIndexing = false
    var errorMessage: String?
    var isPickingFolder = false
    var sidebarSelection: SidebarItem? = .allNotes {
        didSet {
            if case .folder(let path)? = sidebarSelection {      // its row is shown in the sidebar's tree: the list is made once, below, whatever that changes
                selectionWillRefreshList = true
                updateState { $0.expandAncestors(of: path) }
                selectionWillRefreshList = false
            }
            plannerView = nil
            Signposts.measure("folder.switch") { refreshList() }
            rememberPlace()
        }
    }
    var noteSelection: String? {
        didSet {
            #if DEBUG
            if debugSelectionTrail != nil { debugSelectionTrail?.append(noteSelection) }
            #endif
            if noteSelection != oldValue { openEditor() }
            if noteSelection != nil { plannerView = nil }      // a note chosen is read in place of it
            rememberPlace()
        }
    }
    #if DEBUG
    /// Debug builds: every value `noteSelection` is given while this is not nil, in order (the sequence scenarios ask what it passed through).
    @ObservationIgnored var debugSelectionTrail: [String?]?
    #endif
    /// A view of the planner shown in the note's place (`toggleTimeline`, `showProgress`): no note is selected while it is, and choosing a note or a folder ends it.
    private(set) var plannerView: PlannerView?
    var isTimelineShown: Bool { plannerView == .timeline }
    var isProgressShown: Bool { plannerView == .progress }
    /// The open note's editor. Lives here, not in a view, so unsaved edits survive the note disappearing from the list.
    private(set) var editor: NoteEditor?
    /// The notes open in windows of their own, by the window's token. Changed only by `VaultStore+Windows`, which is in another file.
    var windowEditors: [UUID: NoteEditor] = [:]
    /// A message the user must see (for example, edits that were rescued into a copy).
    var notice: String?
    /// The app's own per-vault settings (pins, sort order per folder). Loaded with the vault, saved beside its notes.
    private(set) var state = VaultState() {
        didSet {
            guard state != oldValue else { return }
            stateVersion += 1
            if !selectionWillRefreshList { refreshList() }
            if !isAdoptingState { saveState() }
            if stateCanSave, remembersPlace, let root = vaultURL { snapshots.keep(state, for: root) }      // for the next launch to show before the file is read
        }
    }
    var searchText = "" { didSet { if searchText != oldValue { searchChanged() } } }
    /// What the search overlay lists for `searchText`, best match first, and the text around each match by note id. Apart from
    /// `noteGroups`: searching does not change the list behind the overlay.
    private(set) var searchResults: [NoteRecord] = []
    private(set) var snippets: [String: String] = [:]
    /// Something to ask the person (a name, or a yes/no); see `VaultStore+Operations`.
    var prompt: Prompt?
    var promptText = ""
    /// Whether the search overlay is showing.
    private(set) var isSearchPresented = false
    /// The note list for the current sidebar selection and sort, computed once per change rather than on every redraw.
    private(set) var noteGroups: [NoteGroup] = []
    /// The folders whose child folders the person has hidden (`ChildFolders`), which stay so the next time: the store's, as the list's header (the menu) and the list share it.
    private var hiddenChildFolders = CollapsedSections.load(.hiddenFolders) { didSet { hiddenChildFolders.save() } }

    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var reindexTask: Task<Void, Never>?
    @ObservationIgnored private let conflicts = ConflictFlagCheck()
    /// What `refreshIndex(arriving:)` was given, run by the next scan just before it is shown.
    @ObservationIgnored private var beforeNextShow: [() -> Void] = []
    /// The watcher asked for a scan while a folder was being moved or a note renamed, moved, trashed or made (shown already, the disk still
    /// catching up): the scan is made once they are done, and the scan that shows the disk half way is never shown.
    @ObservationIgnored var reloadsWhenSettled = false
    /// The notes that have an operation on the way to disk (`VaultStore+NoteOperations`), and those being made, whose editors wait for their files.
    @ObservationIgnored var noteOperations = NoteOperations()
    @ObservationIgnored var notesBeingMade = Set<String>()
    /// How many scans have been shown, for `refreshIndex` to know that one has been since it asked.
    @ObservationIgnored private var scansShown = 0
    /// The snapshot for the next launch, written once the index has been still for a while.
    @ObservationIgnored let snapshots = SnapshotKeeper()
    @ObservationIgnored private var rememberPlaceTask: Task<Void, Never>?
    @ObservationIgnored private var placeIsUnsaved = false
    /// A change of the settings is being made by a change of the selection (`sidebarSelection`), which makes the list itself once it is done.
    @ObservationIgnored private var selectionWillRefreshList = false
    /// The reading of changed notes that was last asked for: the next waits for it, so that what is read first is shown first.
    @ObservationIgnored var lastReconcile: Task<Void, Never>?
    /// How many scans of the whole vault have been started: the lists are kept up to date without one (`VaultStore+Changes`), and a scenario checks it.
    @ObservationIgnored private(set) var scansStarted = 0
    @ObservationIgnored var settleWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// False while a vault's state is being loaded (so loading does not write it back) and for a vault whose file could not be read.
    @ObservationIgnored private var stateCanSave = false
    /// While the settings file is being read (`loadState`): which reading it is, so that a late one for a vault left is ignored. What is shown meanwhile
    /// is the copy the last scan kept, and the changes made meanwhile wait, to be made again over what the file holds.
    @ObservationIgnored private var stateLoad: UUID?
    @ObservationIgnored private var editsWhileLoadingState: [(inout VaultState) -> Void] = []
    var isLoadingState: Bool { stateLoad != nil }
    @ObservationIgnored private let stateWriter = VaultStateWriter()
    /// Counts the changes made to the settings here, and whether one that was read from the file is being taken up (which is not saved back).
    @ObservationIgnored private var stateVersion = 0
    @ObservationIgnored private var isAdoptingState = false
    /// Set when a vault is opened, cleared when it is first shown (from its snapshot or its first scan), which picks where the person was,
    /// or else the first folder, once there is a tree to pick from.
    @ObservationIgnored private var selectsFirstFolderOnLoad = false
    /// Where the person was when they last left this vault, until it has been shown; and whether where they are is kept for next time
    /// (not for the disposable vaults of the debug scenarios, which must start the same every time).
    @ObservationIgnored private var restoredPlace: LastPlace?
    @ObservationIgnored var remembersPlace = true
    /// Set when a vault is opened, cleared when its first scan is shown, which is when it is known whether it has a Scratchpad (`ensureScratchpad`).
    @ObservationIgnored private var keepsScratchpadAfterScan = false
    /// A folder being moved: shown in its new place at once, with a progress mark, until the move is on disk and indexed.
    var pendingFolderMove: PendingFolderMove?
    /// The folder whose name is being edited in the sidebar, by path (`beginRenameFolder`).
    var renamingFolder: String?
    /// The folder the person has asked to delete, by path, and has not yet answered the question about.
    var folderToDelete: String?
    /// Set just before selecting a note: what its editor should do once the text is shown.
    @ObservationIgnored var pendingHeading: String?
    @ObservationIgnored var focusNextEditor = false
    @ObservationIgnored var pendingProperties: PropertiesChange?
    /// A bookmark keeps the access it was created with. Folders chosen while the app was read-only (key "vaultBookmark")
    /// stay read-only and would refuse every save, so they are not reused: the person chooses the folder once more.
    private let bookmarkKey = "vaultBookmark.readWrite"
    private let readOnlyBookmarkKey = "vaultBookmark"

    init() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openEditors.forEach { $0.flush() }; self?.flushState(); self?.saveLastPlace(); self?.snapshots.flush() }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let store = self { Task { await store.saveOpenEditors() }; store.saveLastPlace(); store.snapshots.flush() } }   // leaving for another app: persist now
        }
        center.addObserver(forName: PlatformApp.didBecomeActive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.openEditors.forEach { editor in Task { await editor.diskMayHaveChanged() } }
                self?.refreshSettings()          // another device may have changed them while this app was in the background
            }
        }
        #if DEBUG
        if openDebugLaunchVault() { runDebugScenarioIfRequested(); return }
        #endif
        restore()
    }

    // MARK: Opening a vault

    func choose(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { errorMessage = "macOS did not grant access to that folder."; return }
        if url == scopedURL { url.stopAccessingSecurityScopedResource() }   // same folder again: keep exactly one outstanding start
        var rememberError: String?
        do {
            UserDefaults.standard.set(try VaultBookmark.make(for: url), forKey: bookmarkKey)
        } catch { rememberError = "Could not remember the folder: \(error.localizedDescription)" }
        open(url)
        errorMessage = rememberError   // after open(), which clears stale errors
    }

    private func restore() {
        if UserDefaults.standard.data(forKey: readOnlyBookmarkKey) != nil {
            UserDefaults.standard.removeObject(forKey: readOnlyBookmarkKey)
            if UserDefaults.standard.data(forKey: bookmarkKey) == nil {      // not yet re-chosen
                errorMessage = "NoahOS can now edit notes. Choose your vault folder once more to give it permission to save."
                return
            }
        }
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        guard let (url, stale) = try? VaultBookmark.resolve(data) else {
            errorMessage = "The saved vault folder can no longer be opened. Choose it again."
            return
        }
        guard url.startAccessingSecurityScopedResource() else { errorMessage = "macOS did not grant access to the saved vault folder."; return }
        if stale, let fresh = try? VaultBookmark.make(for: url) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        open(url)
    }

    func open(_ url: URL, remembering: Bool = true) {
        let interval = Signposts.begin("vault.open")
        defer { interval.end() }
        watcher?.stop(); watcher = nil
        saveLastPlace()                                  // of the old vault
        openEditors.forEach { $0.flush() }               // while the old vault is still accessible
        closeAllWindows()
        if let old = scopedURL, old != url { old.stopAccessingSecurityScopedResource() }
        scopedURL = url
        vaultURL = url
        remembersPlace = remembering
        restoredPlace = remembering ? LastPlace.load(for: url) : nil
        selectsFirstFolderOnLoad = true                  // until the vault is shown: the places chosen on the way are not where the person was
        keepsScratchpadAfterScan = true
        index = .empty
        beforeNextShow = []; reloadsWhenSettled = false   // for the vault that was open
        noteOperations = NoteOperations(); notesBeingMade = []; resumeSettleWaiters()
        snapshots.reset(); lastReconcile = nil
        conflicts.reset()                                // the first scan of a vault asks about every note
        loadState(from: url, remembering: remembering)
        dismissSearch()
        sidebarSelection = .allNotes
        noteSelection = nil
        errorMessage = nil
        if remembering, let snapshot = VaultSnapshot.load(for: url) { show(snapshot) }   // what it had when it was last scanned, until it is scanned again
        reload()
        watcher = VaultWatcher(root: url) { [weak self] changes in
            Task { @MainActor [weak self] in self?.vaultChanged(changes) }
        }
    }

    /// A scan the watcher asks for. While a folder is being moved it waits until the move is shown, so that the disk half moved is never shown
    /// (`relocate`).
    func reload() {
        if pendingFolderMove != nil || isOperating { reloadsWhenSettled = true; return }
        _ = startReindex()
    }

    /// Resolves once the index reflects the disk as of now, even if a newer re-scan replaced this one meanwhile. `arriving` is run just before
    /// that index is shown, in the same step: what must change with it, so that nothing is drawn in between.
    func refreshIndex(arriving: (() -> Void)? = nil) async {
        if let arriving { beforeNextShow.append(arriving) }
        await operationsSettled()               // the disk is not as it will be while a note is being moved, trashed or made
        let shown = scansShown
        var task = startReindex()
        while let t = task {
            await t.value
            await operationsSettled()           // a scan that landed during a note's file work was not shown: the one that settling asks for is
            if scansShown != shown { return }   // one that began after the request has been shown: this one, or a newer one that took its place
            task = reindexTask == t ? startReindex() : reindexTask
        }
    }

    /// Off-main full re-scan. A newer one cancels the one in flight; unchanged notes reuse what was parsed from them, and keep their conflict flag.
    /// Selections are keyed by relative path, so they survive a re-scan.
    private func startReindex() -> Task<Void, Never>? {
        guard let root = vaultURL else { return nil }
        reindexTask?.cancel()
        isIndexing = true
        let previous = index
        scansStarted += 1
        refreshSettings()                    // the scan does not wait for them: they are shown when they arrive
        let task = Task {
            let interval = Signposts.begin("index.scan")
            defer { interval.end() }
            let result = await VaultIndexer.scan(root: root, previous: previous, conflicts: .changedOnly)
            guard !Task.isCancelled, vaultURL == root else { return }   // superseded by a newer reload or another vault
            guard !isOperating else { reloadsWhenSettled = true; return }   // the disk was caught half way through a rename, a move or a trash: not shown
            let arriving = beforeNextShow
            beforeNextShow = []
            arriving.forEach { $0() }
            let filesChanged = result.attachmentPaths != index.attachmentPaths
            if remembersPlace { snapshots.keep(result, unlessSameAs: index, for: root) }
            show(result)
            scansShown += 1
            isIndexing = false
            if keepsScratchpadAfterScan { keepsScratchpadAfterScan = false; Task { await ensureScratchpad() } }
            if filesChanged { openEditors.forEach { $0.embedsChanged() } }
            if isSearching { searchChanged() }
            checkConflictsIfDue(in: root)
        }
        reindexTask = task
        return task
    }

    /// Every note's conflict flag, asked about in the background (`ConflictFlagCheck`) once the scan has put the notes in.
    private func checkConflictsIfDue(in root: URL) {
        conflicts.runIfDue(root: root, notes: index.notes) { [self] flags in
            guard vaultURL == root, let patched = index.applying(conflictFlags: flags) else { return }
            let shown = index
            index = patched
            if remembersPlace { snapshots.keep(patched, unlessSameAs: shown, for: root) }
            refreshList()
        }
    }

    /// Makes `result` what the lists show, and, the first time a vault is shown, puts the person where they were (the folder, and the note
    /// open in it), or in the first folder with its first note open, as a click on it would.
    private func show(_ result: VaultIndex) {
        index = result
        // a note that vanished from disk closes, unless its editor still holds unsaved edits the user must decide about
        if let sel = noteSelection, result.notesByID[sel] == nil, !(editor?.noteID == sel && editor?.isDirty == true) { noteSelection = nil }
        let firstShown = selectsFirstFolderOnLoad
        let shown = selectionAfterScan(result)
        let moved = shown != sidebarSelection
        if moved { sidebarSelection = shown } else { refreshList() }
        if noteSelection == nil {
            if firstShown, let note = restoredPlace?.note, result.notes(in: shown ?? .allNotes).contains(where: { $0.id == note }) { noteSelection = note }
            else if moved { openFirstNote() }
        }
        if firstShown { restoredPlace = nil; rememberPlace() }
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

    /// Shows an index made from the one shown (`VaultIndexPatching`) and, in the same step, the change it brings to the vault's settings (a pin that
    /// follows its note): the list is made once, from both.
    func show(patched: VaultIndex, settings change: ((inout VaultState) -> Void)? = nil) {
        index = patched
        let before = state
        if let change { updateState(change) }
        if state == before { refreshList() }      // a change to the settings makes the list again; without one it is made here
    }

    /// Where the person is is kept for the next launch once they have stayed a moment: moving down a list with the arrow keys is not a write each.
    private func rememberPlace() {
        guard remembersPlace, !selectsFirstFolderOnLoad else { return }
        placeIsUnsaved = true
        rememberPlaceTask?.cancel()
        rememberPlaceTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { saveLastPlace() }
        }
    }

    /// Keeps where the person is, if it has not been kept yet (leaving the app, or the vault).
    func saveLastPlace() {
        rememberPlaceTask?.cancel()
        guard placeIsUnsaved else { return }
        placeIsUnsaved = false
        guard remembersPlace, !selectsFirstFolderOnLoad, let root = vaultURL else { return }
        LastPlace(sidebar: sidebarSelection, note: noteSelection).save(for: root)
    }

    // MARK: What the lists show

    var noteCount: Int { noteGroups.reduce(0) { $0 + $1.notes.count } }

    /// The symbol that goes with `sidebarTitle`.
    var sidebarSymbol: String {
        switch sidebarSelection {
        case .allNotes, nil: "tray.full"
        case .folder: "folder"
        case .tag: "number"
        }
    }

    var sidebarTitle: String {
        return switch sidebarSelection {
        case .allNotes, nil: "All Notes"
        case .folder(let path): path.split(separator: "/").last.map(String.init) ?? path
        case .tag(let t): "#" + t
        }
    }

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
            foldsChanged: { [weak self] id, keys in self?.updateState { $0.setFoldedHeadings(keys, in: id) } },
            notify: { [weak self] message in self?.addNotice(message) },
            saved: { [weak self] id in self?.reconcile([id]) },      // the index takes up what was written, without a scan
            followLink: { [weak self] id, target, heading in self?.follow(target: target, heading: heading, fromFolder: FolderPath.parent(of: id), noteID: id) })
        // where its files are is asked of the editor each time, for the folder it is in now
        editor.embeds = EmbedSource(root: root, locate: { [weak self, weak editor] ref in
            guard let self, let editor else { return nil }
            return EmbedResolver.locate(ref, noteFolder: editor.folder, index: self.index)
        }, filesAdded: { [weak self] in self?.reload() })
        // a note being made has no file yet: `VaultStore+NoteOperations` loads it when it has
        if !notesBeingMade.contains(id) { editor.load(seededWith: index.texts[id]) }
        return editor
    }

    // MARK: Sorting, pins and search

    var sort: NoteSort {
        get { state.sort(for: sidebarSelection) }
        set { state.setSort(newValue, for: sidebarSelection) }
    }

    /// The folders directly in the open folder: none for All Notes or a tag.
    var childFolders: [FolderNode] { folderTree.children(of: sidebarSelection) }
    /// Whether the open folder is the planner folder, which has the Timeline of its pictures to show.
    var showsTimelineButton: Bool { state.isPlanner(sidebarSelection) }

    /// What the Timeline is made of, once there is a vault and a planner folder.
    var timelineSource: TimelineSource? { TimelineSource(root: vaultURL, index: index, state: state) }

    /// Shows the Timeline in the note's place, or goes back to the folder's first note. The list selects nothing while it is shown, so that a click on the
    /// note it had selected is a choice again.
    func toggleTimeline() {
        if isTimelineShown {
            plannerView = nil
            openFirstNote()
        } else {
            show(.timeline)
        }
    }

    /// Shows the goals' results (Progress, a row of the planner folder's list) in the note's place.
    func showProgress() { show(.progress) }

    private func show(_ view: PlannerView) {
        noteSelection = nil
        plannerView = view
    }

    /// The rows at the top of the open folder's list: the planner folder's, the day's note first (`VaultState.plannerItems`).
    var plannerItems: [PlannerItem] { state.plannerItems(in: sidebarSelection, of: index) }
    /// The day's note, which the planner folder's list has as its first row (`VaultState.dailyNoteListed`).
    var dailyNoteListed: NoteRecord? { state.dailyNoteListed(in: sidebarSelection, of: index) }

    /// Whether the open folder's child folders are hidden, which is its own choice (Hide Folders in the list's menu), and hides or shows them again.
    var childFoldersHidden: Bool { hiddenChildFolders.isCollapsed(key: ChildFolders.key(in: sidebarSelection)) }
    func toggleChildFolders() { hiddenChildFolders.toggle(key: ChildFolders.key(in: sidebarSelection)) }

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    func presentSearch() { isSearchPresented = true }

    func dismissSearch() { isSearchPresented = false; searchText = "" }

    func searchChanged() {
        searchTask?.cancel()
        guard isSearching else { searchResults = []; snippets = [:]; return }
        let query = searchText, index = index
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))      // wait for a pause in typing
            guard !Task.isCancelled else { return }
            let found = await NoteSearch.find(query, in: index)
            guard !Task.isCancelled else { return }
            searchResults = found.notes
            snippets = found.snippets
        }
    }

    private func refreshList() {
        noteGroups = NoteListing.groups(in: index, place: sidebarSelection, state: state)
    }

    // MARK: App-owned state

    /// Waits until every settings change made so far is in the file (quitting, and a scenario that reads the file back).
    func flushState() { stateWriter.flush() }

    /// Shows the settings the last scan read (`VaultSnapshot`), or the defaults, at once, and reads the file behind them: reading it can take seconds in
    /// iCloud Drive, and the window is not to wait for that. Nothing is written until it has been read (it would replace what is in it with what is
    /// only a copy), and a change made meanwhile is made again over what it holds (`updateState`).
    private func loadState(from root: URL, remembering: Bool) {
        stateCanSave = false
        editsWhileLoadingState = []
        let loading = UUID()
        stateLoad = loading
        state = remembering ? VaultSnapshot.loadSettings(for: root) ?? VaultState() : VaultState()
        let writer = stateWriter
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(state: VaultState, recovered: Bool), Error> in
                writer.flush()                      // a change still on its way to the file would otherwise be read back as old
                return Result { try VaultStateFile.load(from: root) }
            }.value
            guard stateLoad == loading else { return }       // another vault was opened, or this one again
            finishLoadingState(result)
        }
    }

    private func finishLoadingState(_ result: Result<(state: VaultState, recovered: Bool), Error>) {
        let edits = editsWhileLoadingState
        editsWhileLoadingState = []
        stateLoad = nil
        switch result {
        case .success((let loaded, let recovered)):
            stateWriter.startFrom(loaded)
            stateCanSave = true
            var settings = loaded
            edits.forEach { $0(&settings) }
            isAdoptingState = settings == loaded      // what is in the file is not written back; what was changed meanwhile is
            state = settings
            isAdoptingState = false
            if recovered { addNotice("The app’s settings for this vault (pins and sort orders) could not be read, so they were reset. The old file was kept beside it in .noahos.") }
        case .failure(let error):
            state = VaultState()      // stateCanSave stays false: the file is there but unreadable, so never replace it with defaults
            addNotice("The app’s settings for this vault (pins and sort orders) could not be read (\(error.localizedDescription)), so they are not used or changed in this session.")
        }
    }

    /// The settings as they are in the file: as another device (the phone) left them, or as a save here left them with the other device's
    /// changes in it. Only when nothing here has changed them since they were read and nothing is waiting to be written, so that what is
    /// only in memory is never replaced by an older file; the app's own saves, which the watcher reports too, read back as what is
    /// already held.
    /// Reads the settings file again and takes up what another device changed in it, unless a change here has been made since the read began
    /// (or is waiting to be written): then the file is older than what is held. The scan, the settings file's watcher and the app coming to the
    /// front ask for it; none of them waits for it.
    func refreshSettings() {
        guard let root = vaultURL, stateCanSave else { return }
        let version = stateVersion, wasWritten = stateWriter.isIdle      // a file read while a save was waiting is older than the settings
        Task {
            let onDisk = await Task.detached(priority: .userInitiated) { VaultStateFile.onDisk(in: root) }.value
            guard vaultURL == root, let onDisk, wasWritten, stateVersion == version else { return }
            adoptSettings(onDisk)
        }
    }

    private func adoptSettings(_ onDisk: VaultState) {
        guard stateCanSave, stateWriter.isIdle else { return }
        stateWriter.startFrom(onDisk)
        guard onDisk != state else { return }
        isAdoptingState = true
        state = onDisk
        isAdoptingState = false
    }

    private func saveState() {
        guard stateCanSave, let root = vaultURL else { return }
        let version = stateVersion
        stateWriter.save(state, to: root, onSaved: { [weak self] written in
            // what another device changed meanwhile is in the file now, and shown here, unless a change here has been made since
            Task { @MainActor in if self?.stateVersion == version { self?.adoptSettings(written) } }
        }, onFailure: { [weak self] error in
            Task { @MainActor in self?.errorMessage = "The app’s settings for this vault could not be saved: \(error.localizedDescription)" }
        })
    }

    /// Changes the settings and saves them.
    func updateState(_ change: @escaping (inout VaultState) -> Void) {
        if isLoadingState { editsWhileLoadingState.append(change) }      // made again once the file has been read
        var s = state; change(&s); state = s
    }

    /// Where the app starts, and where it falls back to when the place being shown goes away: the first folder as the sidebar
    /// lists it. (The list of every note is still the fallback for a vault with no folders.)
    var firstFolderItem: SidebarItem? { folderTree.first.map { .folder($0.id) } }

    /// The sidebar's folder tree, in the order the person dragged it into, and with a move that is still being made already
    /// in its new place (the folder keeps the path it will have, so the sidebar does not redraw when the disk catches up), and a rename already
    /// under its new name (keeping its path until the disk has it, so its place, selection and openness stay as they are).
    var folderTree: [FolderNode] {
        guard let move = pendingFolderMove else { return state.ordered(index.folders) }
        if move.isRename { return state.ordered(index.folders.naming(move.folder, move.name)) }   // in its place, under its new name
        var shown = state
        shown.movedFolder(from: move.folder, to: move.newPath)
        if let place = move.placement { shown.placeFolder(move.name, in: move.parent, among: place.names, at: place.index) }
        return shown.ordered(index.folders.moving(move.folder, into: move.parent))
    }

    /// The folders a setting can name: every folder in the vault, and `chosen` even if it has no notes yet (a folder shows in the vault
    /// only once it holds a note), in natural order.
    func folderChoices(including chosen: String) -> [String] {
        var all = folderTree.paths
        if !all.contains(where: { $0.caseInsensitiveCompare(chosen) == .orderedSame }) { all.append(chosen) }
        return all.sorted { naturalOrder($0, $1) }
    }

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

    func sortFolders(in parent: String, names: [String], ascending: Bool) {
        updateState { $0.sortFolders(in: parent, names: names, ascending: ascending) }
    }
}
