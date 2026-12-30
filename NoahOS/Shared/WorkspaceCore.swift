import Foundation
import Observation

/// What the Mac's store (`WorkspaceStore`) and the phone's (`PhoneWorkspace`) are both: the workspace folder the person chose and what is in it, and what the person does to it.
/// Each is a shell over this, which adds what is its platform's alone (the Mac's editors, windows and planner views; the phone's tabs and reader screens) and says, in the
/// methods marked as the shell's, how what happens here reaches them.
///
/// Here is the index and how it is kept up to date (a scan, a note read alone, the watcher), the workspace's settings (`WorkspaceSettings`), the note lists and the search, and
/// everything done to the files as the person does it: a note or folder made, renamed, moved or trashed (`WorkspaceCore+NoteOperations`, `WorkspaceCore+Operations`), shown at once and
/// written behind it, put back with the reason if the disk refuses.
@MainActor @Observable class WorkspaceCore: Noticing, InboxGuarded {
    // MARK: What there is

    /// The workspace folder. Set only by `beginOpening` and `closeWorkspace`.
    var workspaceURL: URL?
    private(set) var index = WorkspaceIndex.empty
    private(set) var isIndexing = false
    /// What went wrong, for the person to see (an operation that was refused, a file that could not be saved).
    var errorMessage: String?
    /// Something to tell the person that is not an error of the workspace: edits that went to a copy beside their note, a link that could not be rewritten.
    var notice: String?
    /// The app's own per-workspace settings (pins, sort order per folder, folds). Loaded with the workspace, saved beside its notes (`WorkspaceSettings`).
    var state: WorkspaceState { settings.state }
    @ObservationIgnored let settings: WorkspaceSettings

    /// Where the person is: the sidebar's choice, and the note open in the list's detail. Both are paths relative to the workspace, so they survive a scan.
    var sidebarSelection: SidebarItem? { didSet { sidebarSelectionChanged() } }
    var noteSelection: String? { didSet { noteSelectionChanged(from: oldValue) } }

    /// The notes New Note made that have no name yet and nothing in them: the title field shows its placeholder for one (`displayedTitle`), it is called Untitled once
    /// the person types in it, and it is thrown away when they go to another note without (`discardIfBlank`).
    var blankNotes: Set<String> = []

    /// The note list for the sidebar's choice, in its sort order, with the pinned notes first.
    private(set) var noteGroups: [NoteGroup] = []
    /// The lists of the places shown, made again only when what they are made of has changed.
    @ObservationIgnored let lists = NoteListCache()

    var searchText = "" { didSet { if searchText != oldValue { searchChanged() } } }
    /// What the search lists for `searchText`, best match first, and the text around each match by note id. Apart from `noteGroups`: searching does not change the list behind it.
    private(set) var searchResults: [NoteRecord] = []
    private(set) var snippets: [String: String] = [:]
    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The folders whose child folders the person has hidden (`ChildFolders`), which stay so the next time: the list's header (the menu) and the list share it.
    var hiddenChildFolders = CollapsedSections.load(.hiddenFolders) { didSet { hiddenChildFolders.save() } }

    /// A folder being moved or renamed: shown in its new place at once, with a progress mark, until the move is on disk and indexed.
    var pendingFolderMove: PendingFolderMove?

    // MARK: Keeping up

    @ObservationIgnored private var watcher: WorkspaceWatcher?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    /// The priority of the scan in flight, which a quieter request for another does not lower.
    @ObservationIgnored private var scanPriority: TaskPriority?
    @ObservationIgnored private let conflicts = ConflictFlagCheck()
    @ObservationIgnored private let searchDebounce = Debouncer()
    /// What `refreshIndex(arriving:)` was given, run by the next scan just before it is shown.
    @ObservationIgnored private var beforeNextShow: [() -> Void] = []
    /// How many scans have been shown, for `refreshIndex` to know that one has been since it asked.
    @ObservationIgnored private var scansShown = 0
    /// How many scans of the whole workspace have been started: the lists are kept up to date without one (`reconcile`), and a scenario checks it.
    @ObservationIgnored private(set) var scansStarted = 0
    /// How many times `adopt` has changed the index: a scan that found nothing new leaves it where it was.
    @ObservationIgnored private(set) var indexRevision = 0
    /// The reading of changed notes that was last asked for: the next waits for it, so that what is read first is shown first.
    @ObservationIgnored private var lastReconcile: Task<Void, Never>?
    /// The watcher asked for a scan while a folder was being moved or a note renamed, moved, trashed or made (shown already, the disk still catching up): the scan is made
    /// once they are done, and the scan that shows the disk half way is never shown.
    @ObservationIgnored var reloadsWhenSettled = false
    /// The notes that have an operation on the way to disk (`WorkspaceCore+NoteOperations`), and those being made, whose editors (the Mac's) wait for their files.
    @ObservationIgnored let noteOperations = NoteOperations()
    @ObservationIgnored var notesBeingMade = Set<String>()
    /// The snapshot for the next launch, written once the index and the settings have been still for a while, and when the app leaves the front.
    @ObservationIgnored let snapshots = SnapshotKeeper()
    /// Whether what is seen of the workspace (the last scan, the settings, where the person was) is kept for the next launch: not for the disposable workspaces of the debug
    /// scenarios, which must start the same every time.
    @ObservationIgnored var remembers = true
    /// The folder whose security scope this workspace holds, to let go of when another is opened.
    @ObservationIgnored private var scopedURL: URL?

    init(setsAsideUnreadable: Bool, place: SidebarItem?) {
        LegacyStorage.migrate()      // before anything reads the saved folder or the last scan
        settings = WorkspaceSettings(setsAsideUnreadable: setsAsideUnreadable)
        sidebarSelection = place
        settings.didChange = { [weak self] in self?.settingsChanged() }
        settings.tell = { [weak self] in self?.settingsTrouble($0) }
    }

    // MARK: What the shell says

    /// The sidebar's choice changed. The shell adds what it keeps with it.
    func sidebarSelectionChanged() { refreshList() }

    /// The note open changed. The shell opens it.
    func noteSelectionChanged(from old: String?) {}

    /// A scan is ready to be shown: the index becomes `result` (`adopt`) and what follows from it, where the person is being one (the shell's choice).
    func showScanned(_ result: WorkspaceIndex) {
        adopt(result)
        refreshList()
    }

    /// Told, once the index is shown or patched, that it may be different (the Mac's cloud copy follows it). Set by the app; not part of the workspace's state.
    @ObservationIgnored final var indexChanged: (() -> Void)?

    /// The scan is shown. `attachmentsChanged`: the workspace's files other than notes are not as they were, which an open note's embedded files may show.
    func scanShown(attachmentsChanged: Bool) {}

    /// Shows the note: in the place that lists it, selected, and at `heading` and with the caret in it if asked. The shell's way of showing a note. `inPlace`: the place open stays
    /// as it is, whether or not it lists the note (the planner's days, whose notes are in the year folders, open them from the planner folder's list without leaving it).
    func open(noteID id: String, heading: String? = nil, focus: Bool = false, inPlace: Bool = false) {}

    /// The sessions of the notes open on `id`, in every screen or window that has it open. The shell's.
    func openSessions(of id: String) -> [NoteFileSession] { [] }

    /// Writes what is typed in the open notes: in those about to move or go (`held`, where their files still are) and in the others, which links are about to be rewritten
    /// in. The shell's.
    func saveOpenNotes(held: [NoteFileSession] = []) async {}

    /// Notes were renamed or moved (`moves`: old id to new): the open notes are the same ones under their new ids (the editor, the screen, its text, caret and undo), and the
    /// selection follows. The shell adds what is its own.
    func openNotesMoved(_ moves: [String: String]) {
        if let selected = noteSelection, let new = moves[selected] { noteSelection = new }
    }

    /// Notes are gone (trashed, or never made): no selection names them, and what was open on them is closed. `neighbour` is the note beside the first in the list, if the
    /// list is the open one, for a shell that moves on to it. The shell adds what is its own.
    func openNotesLeft(_ ids: Set<String>, neighbour: String?) {
        blankNotes.subtract(ids)
        if let selected = noteSelection, ids.contains(selected) { noteSelection = neighbour }
    }

    /// The note's file is on disk now, where it was being made. The shell lets what waited for it read it.
    func noteWasMade(_ id: String) {}

    /// Folders' notes moved, or went, on disk (`newID` says where each is now, nil if gone): the open notes follow. The shell's, for what is open besides the main one.
    func relocateOpenNotes(_ newID: @escaping (String) -> String?) {}

    /// A link names a note that is not there: the shell asks the person whether to make it.
    func linkTargetMissing(_ target: String, fromFolder folder: String) {}

    /// A folder's name is about to be changed from the person's choice of it (the sidebar's field for it is closed).
    func folderRenameAsked(_ folder: String) {}

    /// What a note or folder that is trashed is said to be: "moved to the Trash", or on the phone "deleted".
    var trashVerb: String { "moved to the Trash" }

    // MARK: Opening a workspace

    /// Where the workspace folder is remembered, and what the person is told when it cannot be got back. The shell's.
    var bookmarkKey: String { "workspaceBookmark" }

    /// What the person is told when the system did not grant access to the folder they picked, or nil where that is no reason to refuse (the phone opens a folder in its own container that way).
    var accessNotGrantedMessage: String? { nil }

    /// Opens the folder as the workspace: each app's own (the Mac closes its windows, the phone goes to its folder list). `scopeStarted`: access to it was started and is to be let go of when another is opened.
    func open(_ folder: URL, scopeStarted: Bool, remembering: Bool) {}

    /// Starts on a workspace: what was of the one open is let go of, and everything that is made from the workspace starts again, from what the last scan and the settings file
    /// had until they are read. The shell sets the selections and starts the scan and the watcher (`startWatching`).
    func beginOpening(_ folder: URL, scopeStarted: Bool, remembering: Bool) {
        stopWatching()
        workspaceURL = folder
        scopedURL = scopeStarted ? folder : nil
        remembers = remembering
        index = .empty
        beforeNextShow = []; reloadsWhenSettled = false; pendingFolderMove = nil; lastReconcile = nil      // for the workspace that was open
        noteOperations.reset(); notesBeingMade = []; blankNotes = []
        snapshots.reset(); lists.reset()
        conflicts.reset()                    // the first scan of a workspace asks about every note
        settings.open(folder, startingWith: remembering ? WorkspaceSnapshot.loadSettings(for: folder) ?? WorkspaceState() : WorkspaceState())
        errorMessage = nil
    }

    /// The folder cannot be read: no workspace is open.
    func closeWorkspace() {
        stopWatching()
        workspaceURL = nil
        settings.open(nil, startingWith: WorkspaceState())
    }

    /// Watches the workspace for changes made by anything else, and is told of them (`workspaceChanged`).
    func startWatching() {
        guard let root = workspaceURL else { return }
        watcher = WorkspaceWatcher(root: root) { [weak self] changes in
            Task { @MainActor [weak self] in self?.workspaceChanged(changes) }
        }
    }

    private func stopWatching() {
        watcher?.stop(); watcher = nil
        scanTask?.cancel()
        isIndexing = false; scanPriority = nil      // the scan that was cancelled never says so
        conflicts.cancel()
        scopedURL?.stopAccessingSecurityScopedResource(); scopedURL = nil
    }

    /// The first scan of a workspace whose last scan was kept (`WorkspaceSnapshot`): shown until it is scanned again, which then reads only what changed. The snapshot is read off the
    /// main actor, so the list is not waited for.
    func startFirstScan() {
        guard let folder = workspaceURL else { return }
        isIndexing = true
        Task {
            let snapshot = await offMain { WorkspaceSnapshot.load(for: folder) }
            guard workspaceURL == folder else { return }
            if let snapshot, index.notes.isEmpty { showScanned(snapshot); readHomeNotes() }
            reload()
        }
    }

    // MARK: Keeping the index up to date

    /// The watcher saw a change, after a quiet period: the settings file is read again if it was that, a note's file is read alone and patched into the index (`reconcile`) if
    /// that is all it was, and anything else (a folder, an attachment, an iCloud stub, a great many notes at once) is a scan. A scan asked for while a folder is being moved or
    /// a note changed waits until it is shown (`reload`).
    func workspaceChanged(_ changes: WorkspaceChanges) {
        if changes.settings { settings.refresh() }
        if changes.readsNotesAlone { reconcile(changes.notes) }
        else if changes.needsScan || !changes.notes.isEmpty { reload(priority: .utility) }
    }

    /// Scans the workspace off the main actor; a newer scan replaces the one in flight. Unchanged notes are not read again. What the person asked for (the default: opening a
    /// workspace, a change they made) is scanned at once; what the system reports (a file changed, the app came forward) at `.utility`, which spends less energy, unless a scan
    /// asked for sooner is in flight. While a folder is being moved or a note changed it waits until that is shown (`reloadIfSettled`): the scan would show the disk half way.
    func reload(priority: TaskPriority = .userInitiated) {
        if pendingFolderMove != nil || isOperating { reloadsWhenSettled = true; return }
        startScan(priority: priority)
    }

    /// The scan that was held back while a folder or a note was being changed, if one was.
    func reloadIfSettled() {
        guard reloadsWhenSettled, pendingFolderMove == nil, !isOperating else { return }
        reloadsWhenSettled = false
        reload()
    }

    /// Whether an operation on a note is on the way: a scan, or an operation on a folder, would meet the disk half way.
    var isOperating: Bool { noteOperations.isOperating }

    /// `reload`, which returns once the index has seen the workspace as it is now, even if a newer scan replaced this one meanwhile (the watcher, the app coming forward): a
    /// scan that was replaced never shows, so waiting for it alone would return before the change is in. `arriving` is run just before that index is shown, in the same
    /// step: what must change with it, so that nothing is drawn in between.
    func refreshIndex(arriving: (() -> Void)? = nil) async {
        if let arriving { beforeNextShow.append(arriving) }
        await noteOperations.untilScanned(shown: { scansShown }, current: { scanTask }, start: { startScan(priority: .userInitiated) })
    }

    @discardableResult
    private func startScan(priority: TaskPriority) -> Task<Void, Never>? {
        guard let root = workspaceURL else { return nil }
        scanTask?.cancel()
        isIndexing = true
        scansStarted += 1
        settings.refresh()                    // the scan does not wait for them: they are shown when they arrive
        let previous = index
        let priority = max(priority, scanPriority ?? .background)
        scanPriority = priority
        let task = Task {
            let interval = Signposts.begin("index.scan")
            defer { interval.end() }
            let result = await WorkspaceIndexer.scan(root: root, previous: previous, conflicts: .changedOnly, priority: priority)
            guard !Task.isCancelled, workspaceURL == root else { return }      // superseded by a newer scan or another workspace
            scanPriority = nil
            guard !isOperating else { reloadsWhenSettled = true; return }      // the disk was caught half way through a rename, a move or a trash: not shown
            let arriving = beforeNextShow
            beforeNextShow = []
            arriving.forEach { $0() }
            let attachmentsChanged = result.attachmentPaths != index.attachmentPaths
            if remembers { snapshots.keep(result, unlessSameAs: index, for: root) }
            let revision = indexRevision
            showScanned(result)
            scansShown += 1
            isIndexing = false
            scanShown(attachmentsChanged: attachmentsChanged)
            if indexRevision != revision {      // a scan that found nothing new tells nothing to the cloud copy and does not search again
                indexChanged?()
                if isSearching { searchChanged() }
            }
            checkConflictsIfDue(in: root)
        }
        scanTask = task
        return task
    }

    /// Reads the files of these notes alone, in the order asked, and shows what differs from the index. Held back while a note or a folder is being changed (the disk is half
    /// way there): the scan that follows it takes it up. This app's own save of a note is taken up the same way the moment it is written, so that the report of it that follows
    /// finds nothing new.
    func reconcile(_ ids: Set<String>) {
        guard let root = workspaceURL else { return }
        if pendingFolderMove != nil || isOperating { reloadsWhenSettled = true; return }
        let before = lastReconcile
        lastReconcile = Task {
            await before?.value
            let known = ids.reduce(into: [String: NoteRecord]()) { known, id in
                guard let note = index.notesByID[id], index.texts[id] != nil || note.contentSkipped else { return }      // a note whose text is not in the index yet is read
                known[id] = note
            }
            let readings = await offMain {
                ids.reduce(into: [String: WorkspaceIndexer.NoteReading]()) { $0[$1] = WorkspaceIndexer.readNote($1, root: root, known: known[$1]) }
            }
            guard workspaceURL == root else { return }
            guard pendingFolderMove == nil, !isOperating else { reloadsWhenSettled = true; return }
            guard let patched = index.reconciling(readings) else { return }
            let shown = index
            show(patched: patched)
            if remembers { snapshots.keep(patched, unlessSameAs: shown, for: root) }
        }
    }

    /// Every note's conflict flag, asked about in the background (`ConflictFlagCheck`) once the scan has put the notes in.
    private func checkConflictsIfDue(in root: URL) {
        guard ICloudFile.isInICloud(root) else { return }      // a workspace that is not in iCloud has no versions from another device to find
        conflicts.runIfDue(root: root, notes: index.notes) { [self] flags in
            guard workspaceURL == root, let patched = index.applying(conflictFlags: flags) else { return }
            let shown = index
            index = patched
            if remembers { snapshots.keep(patched, unlessSameAs: shown, for: root) }
            refreshList()
        }
    }

    /// Makes `result` the index shown. For `showScanned`, and the first scan's snapshot. An index that shows the workspace as the one shown does is not set: nothing that reads
    /// the index is drawn again for a scan that found nothing new.
    final func adopt(_ result: WorkspaceIndex) {
        guard !result.hasSameContent(as: index) else { return }
        index = result
        indexRevision += 1
    }

    /// Shows an index made from the one shown (`WorkspaceIndexPatching`) and, in the same step, the change it brings to the workspace's settings (a pin that follows its note): the
    /// list is made once, from both. The scan that follows confirms it.
    func show(patched: WorkspaceIndex, settings change: ((inout WorkspaceState) -> Void)? = nil) {
        index = patched
        let before = state
        if let change { updateState(change) }
        if state == before { refreshList() }      // a change to the settings refreshes the list; without one it is refreshed here
        indexChanged?()
        if isSearching { searchChanged() }
    }

    // MARK: What the lists show

    /// The list of the place shown. A change that leaves it as it was (a folder opened in the sidebar, a heading folded) neither makes it again nor sets it, so nothing that
    /// shows it is drawn again.
    final func refreshList() {
        let made = lists.groups(in: index, place: sidebarSelection, state: state)
        if made != noteGroups { noteGroups = made }
    }

    /// Whether the note is the workspace's Scratchpad, which has no formatting controls (the phone reads it in its own tab, the Mac in the right sidebar or a window).
    func isScratchpad(_ id: String) -> Bool { Scratchpad.note(in: index)?.id == id }

    /// What the list shows: the chosen place, or All Notes before there is one.
    var place: SidebarItem { sidebarSelection ?? .allNotes }

    /// The folder new notes go in: the open folder, else the workspace root.
    var currentFolder: String { place.folderPath }

    /// The sidebar's folders, in the order the workspace's settings give them, with a move or a rename that is still being made already shown.
    var folderTree: [FolderNode] { state.orderedFolders(of: index, pending: pendingFolderMove) }

    /// The folders a setting can name: every folder in the workspace, and `chosen` even if it has no notes yet (a folder shows in the workspace
    /// only once it holds a note), in natural order.
    func folderChoices(including chosen: String) -> [String] {
        var all = folderTree.paths
        if !all.contains(where: { $0.caseInsensitiveCompare(chosen) == .orderedSame }) { all.append(chosen) }
        return all.sorted { naturalOrder($0, $1) }
    }

    final func searchChanged() {
        searchDebounce.cancel()
        guard isSearching else { searchResults = []; snippets = [:]; return }
        let query = searchText, index = index
        searchDebounce.schedule(after: .milliseconds(120)) { [self] in      // wait for a pause in typing
            let found = await NoteSearch.find(query, in: index)
            guard !Task.isCancelled else { return }
            searchResults = found.notes
            snippets = found.snippets
        }
    }

    /// What the Goals and the Feed show of this workspace: read from its notes. The progress note is read once for each text it has, not each time Progress or its row is drawn.
    var goalsContent: GoalsContent { GoalsContent.make(index: index, state: state, isScanning: isIndexing, read: readProgress) }
    var feedTopics: [FeedTopic] { Feed.topics(in: index, state: state) }

    /// The tasks the goals check suggests that have not been added to a day or dismissed here or on another device (`TasksModel.suggestions`, which also leaves out
    /// those like a reminder).
    var taskSuggestions: [TaskSuggestion] {
        guard case .ready(let dashboard, _) = goalsContent else { return [] }
        return TaskSuggestion.shown(dashboard.suggestedTasks ?? [], used: Set(state.usedSuggestions))
    }

    /// A suggested task was added to a day or dismissed: it is not suggested again, on any device.
    func useSuggestion(_ id: String) {
        updateState { state in if !state.usedSuggestions.contains(id) { state.usedSuggestions.append(id) } }
    }
    @ObservationIgnored private var progressReading: (text: String, reading: GoalsProgressNote.Reading)?

    private func readProgress(_ text: String) -> GoalsProgressNote.Reading {
        if let kept = progressReading, kept.text == text { return kept.reading }
        let reading = GoalsProgressNote.read(text)
        progressReading = (text, reading)
        return reading
    }

    /// A workspace shown from its snapshot has its notes and not their text, which its scan reads, all of it, before it is shown: the notes Home is made from (the goals check's and the
    /// development plan) are read now, alone, so that Home is whole at once.
    final func readHomeNotes() {
        reconcile(GoalsContent.sources(index: index, state: state))
    }

    // MARK: Settings

    /// The settings changed (here, or by what another device left in the file): what is made from them is made again, and a copy is kept for the next launch to show before the
    /// file is read.
    private func settingsChanged() {
        refreshList()
        if settings.canSave, remembers, let root = workspaceURL { snapshots.keep(state, for: root) }
    }

    /// What the settings' file could not do, said to the person: one message, not one for every change.
    private func settingsTrouble(_ trouble: WorkspaceSettings.Trouble) {
        switch trouble {
        case .reset, .unreadable: addNotice(trouble.message)
        case .saveFailed: errorMessage = trouble.message
        }
    }

    /// Changes the settings: shown at once, and written behind it, with what another device wrote to the file meanwhile kept.
    func updateState(_ change: @escaping (inout WorkspaceState) -> Void) { settings.update(change) }

    /// How the notes of a place are sorted.
    func sort(for place: SidebarItem?) -> NoteSort { state.sort(for: place) }
    func setSort(_ new: NoteSort, for place: SidebarItem?) { updateState { $0.setSort(new, for: place) } }

    /// Puts a folder's folders in name order, A to Z or Z to A.
    func sortFolders(in parent: String, names: [String], ascending: Bool) {
        updateState { $0.sortFolders(in: parent, names: names, ascending: ascending) }
    }

    /// The headings folded in a note, which stay folded the next time it is opened (here, and on the other app and device).
    func setFolds(_ keys: Set<String>, in id: String) { updateState { $0.setFoldedHeadings(keys, in: id) } }

    func isPinned(_ id: String) -> Bool { state.pins.contains(id) }

    /// Pins the note, or takes its pin away.
    func togglePin(_ id: String) { updateState { $0.togglePin(id) } }

    /// What the note's menu can do with its properties, as the index last read the note (an open note's own menu has the text as it is typed).
    func propertiesChange(for id: String) -> PropertiesChange? { index.texts[id].flatMap { NoteProperties.change(for: $0) } }

    /// Cleans up the note's formatting (`FormatCleanup`) in its file, after what was typed in it is saved; an open note reads it again as it does any change to its file. Said
    /// only when the note is left as it was for a reason. The shell cleans an open note in its editor instead, where it is one undo step.
    func cleanUpFormatting(_ id: String) {
        Task {
            await saveOpenNotes()
            _ = await perform("“\(FormatCleanup.displayName(of: id))” could not be cleaned up") { root in
                let result = try FormatCleanup.cleanUp(fileAt: root.appendingPathComponent(id))
                return Outcome(id: id, notice: result == .declined ? FormatCleanup.declinedNotice(for: id) : nil)
            }
        }
    }

    // MARK: Going to a note

    /// Follows a link: to the note it names, which is opened, when there is exactly one (its id is returned); where there are several it is said so; where there is none the
    /// shell asks whether to make it. A link to something else is the shell's.
    @discardableResult
    final func follow(target: String, heading: String? = nil, fromFolder folder: String) -> String? {
        switch index.resolveNote(target, from: folder) {
        case .found(let id):
            open(noteID: id, heading: heading)
            return id
        case .ambiguous(let ids):
            errorMessage = "More than one note is called “\(target)”: \(ids.joined(separator: ", ")). Use the folder in the link to say which."
        case .missing:
            linkTargetMissing(target, fromFolder: folder)
        }
        return nil
    }
}
