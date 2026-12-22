import SwiftUI
import UIKit
import Observation

/// The vault folder the person picked, and what is in it: the notes, the app's settings read from the vault (pins, sort orders,
/// folder order) and what the sidebar, the note list and the search show. The folder is chosen once with the system picker and
/// remembered as a bookmark. Everything is re-read when the app comes to the front and whenever iCloud reports a change.
/// What is written to the vault from here is the notes the person edits (`NoteFileSession`), what the person does to them (`PhoneVault+NoteOperations`,
/// `PhoneVault+Operations`: shown at once, the files following), and the pins, sort orders and folds in the app's settings (`.noahos/state.json`,
/// `VaultSettings`, which the Mac keeps the same way).
@MainActor @Observable final class PhoneVault: Noticing {
    private(set) var url: URL?
    private(set) var index = VaultIndex.empty
    private(set) var isScanning = false
    var errorMessage: String?
    /// Something to tell the person that is not an error of the vault: edits that went to a copy beside their note.
    var notice: String?
    /// The app's settings for this vault (`VaultSettings`): what the person changed here is shown at once and written behind it.
    var state: VaultState { settings.state }
    @ObservationIgnored let settings = VaultSettings(setsAsideUnreadable: false)      // the phone does not move a file of the vault aside

    /// Where the person is: the sidebar's choice, and the note open in the reader. Both are paths relative to the vault, so they
    /// survive a re-scan.
    var sidebarSelection: SidebarItem? { didSet { sidebarSteps = []; refreshList() } }
    /// The folders opened from the list of that choice, one inside the other: the Notes tab slides to each as it does to the first. A new choice starts again.
    var sidebarSteps: [String] = []
    var noteSelection: String?
    /// Where the person is in a tab of one folder's own (the Inbox's, the Planner's): the folder open in it, which is the tab's own (nil) or one of the
    /// folders in it, and the note open from it. Each has its own place from the Notes tab's, which they leave as they are.
    struct TabPlace: Equatable {
        var folder: SidebarItem?
        var note: String?
    }
    var inboxTab = TabPlace()
    var plannerTab = TabPlace()
    /// The headings of the note lists the person has rolled up (a folder's note groups, its Folders heading), and the folders whose child folders they
    /// have hidden, which stay so the next time (`CollapsedSections`). The vault's, not a list's: the lists of a tab's stack all keep to one answer.
    var collapsedHeadings = CollapsedSections.load(.notes) { didSet { collapsedHeadings.save() } }
    var hiddenChildFolders = CollapsedSections.load(.hiddenFolders) { didSet { hiddenChildFolders.save() } }
    /// The note list for the sidebar's choice, in its sort order, with the pinned notes first.
    private(set) var noteGroups: [NoteGroup] = []

    /// The lists of the places shown, made again only when what they are made of has changed (the screens ask for theirs each time they are drawn).
    @ObservationIgnored private let lists = NoteListCache()

    /// The note list of any place, as `noteGroups` is of the sidebar's choice: for the screens of a tab of one folder, which may hold several at once.
    func groups(for place: SidebarItem) -> [NoteGroup] { lists.groups(in: index, place: place, state: state) }

    /// What a note's row shows, as values, so that a row is drawn again when these change and not whenever the index or the settings do.
    func rowModel(of note: NoteRecord, detail: String) -> NoteRowModel {
        NoteRowModel(note: note, detail: detail, isPinned: isPinned(note.id),
                     thumbnail: url.flatMap { root in index.thumbnailAttachment(for: note.id).map { root.appendingPathComponent($0) } })
    }

    var searchText = "" { didSet { if searchText != oldValue { searchChanged() } } }
    /// Whether the search page is up: from a screen's search field being tapped until a note is chosen from what it found or it is closed
    /// (`endSearch`).
    private(set) var isSearchActive = false
    private(set) var searchResults: [NoteRecord] = []
    private(set) var snippets: [String: String] = [:]
    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    func beginSearch() { isSearchActive = true }

    /// Closes the search page: its text goes.
    func endSearch() {
        searchText = ""
        isSearchActive = false
    }

    /// The note just made, which the editor puts the caret in when it opens.
    var noteToFocus: String?

    @ObservationIgnored private var scopeStarted = false
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private let conflicts = ConflictFlagCheck()
    /// What `refreshIndex(arriving:)` was given, run by the next scan just before it is shown.
    @ObservationIgnored private var beforeNextShow: [() -> Void] = []
    /// The notes that have an operation on the way to disk (`PhoneVault+NoteOperations`), and those being made, whose reader waits for their files.
    @ObservationIgnored let noteOperations = NoteOperations()
    @ObservationIgnored var notesBeingMade = Set<String>()
    /// A folder being moved or renamed: shown in its new place at once, until the move is on disk and indexed (`PhoneVault+Operations`).
    var pendingFolderMove: PendingFolderMove?
    /// A scan was asked for while a folder was being moved or a note renamed, moved, trashed or made (shown already, the disk still catching up): it is made once
    /// they are done, and the scan that shows the disk half way is never shown.
    @ObservationIgnored var reloadsWhenSettled = false
    /// How many scans have been shown, for `refreshIndex` to know that one has been since it asked.
    @ObservationIgnored private var scansShown = 0
    /// The notes open in the reader screens (`OpenReaders`).
    @ObservationIgnored let readers = OpenReaders()
    /// The priority of the scan in flight, which a quieter request for another does not lower.
    @ObservationIgnored private var scanPriority: TaskPriority?
    private let bookmarkKey = "vaultBookmark"
    /// Whether the scanned index is kept for the next launch (`VaultSnapshot`): not for the disposable vaults of the debug scenarios, which start the same every time.
    @ObservationIgnored private var savesSnapshot = true
    /// The snapshot for the next launch, written once the index and the settings have been still for a while, and when the app leaves the front (as on the Mac).
    @ObservationIgnored private let snapshots = SnapshotKeeper()

    init() {
        settings.didChange = { [weak self] in self?.settingsChanged() }
        settings.tell = { [weak self] trouble in
            if case .saveFailed = trouble { self?.errorMessage = trouble.message } else { self?.addNotice(trouble.message) }      // as on the Mac: one message, not one for every change
        }
        if let path = Self.launchValue("-devVault") {
            #if DEBUG
            BenchVault.generateIfRequested(at: URL(fileURLWithPath: path))
            #endif
            open(URL(fileURLWithPath: path), scopeStarted: false, remembering: ProcessInfo.processInfo.arguments.contains("-devRemember"))
            if let folder = Self.launchValue("-devFolder") { sidebarSelection = .folder(folder) }   // Debug builds: where to start
            if let note = Self.launchValue("-devNote") { noteSelection = note }
            if let note = Self.launchValue("-devInboxNote") { inboxTab.note = note }      // the same, for the Inbox tab
            if let text = Self.launchValue("-devSearch") { beginSearch(); searchText = text }   // an empty text: the search page, as it is when tapped
            launchAction("-devRenameFolder") { self.renameFolder($0, to: $1) }          // `old:new`
            launchAction("-devMoveNote") { self.moveNote($0, into: $1) }                // `note:into`
            launchAction("-devMoveFolder") { self.moveFolder($0, into: $1) }            // `folder:into` (empty for the top level)
            if Self.launchValue("-devShowSearch") != nil { Task { try? await Task.sleep(for: .seconds(2)); beginSearch() } }   // the field tapped, two seconds in
        } else { restore() }
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapshots.flush() }
        }
        NotificationCenter.default.addObserver(forName: PlatformApp.didBecomeActive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rescan(priority: .utility)   // changes made by a writer that skips file coordination are not announced
                self?.settings.refresh()           // and another device may have changed the settings while this app was in the background
            }
        }
    }

    /// Where the embedded files of a note in `folder` are: found in the vault's index, read from where the vault is.
    func embedSource(forNoteIn folder: String) -> EmbedSource? {
        guard let root = url else { return nil }
        return EmbedSource(root: root) { [weak self] ref in
            self.flatMap { EmbedResolver.locate(ref, noteFolder: folder, index: $0.index) }
        }
    }

    /// What the Goals and the Feed show of this vault: read from its notes, as on the Mac.
    var goalsContent: GoalsContent { GoalsContent.make(index: index, state: state) }
    var feedTopics: [FeedTopic] { Feed.topics(in: index, state: state) }

    /// Which lines of the sidebar (its headings and folders, by the sidebar's own names for them) the person left open, if they have opened
    /// or closed one. Kept on this device for this vault (the Mac keeps its own in the vault's settings: `AUDIT-PLAN.md` I2).
    var savedSidebarExpansion: Set<String>? {
        url.flatMap { UserDefaults.standard.stringArray(forKey: Self.expansionKey($0)) }.map(Set.init)
    }

    func saveSidebarExpansion(_ lines: Set<String>) {
        if let url { UserDefaults.standard.set(lines.sorted(), forKey: Self.expansionKey(url)) }
    }

    private static func expansionKey(_ vault: URL) -> String { "sidebarExpansion:\(vault.path)" }

    /// The sidebar's folders, in the order the vault's settings give them, with a move or a rename that is still being made already shown.
    var folderTree: [FolderNode] { state.orderedFolders(of: index, pending: pendingFolderMove) }

    /// The vault's folders as the tabs show them: the inbox's, with the folders in it, for the tab of its own (it is there before it has a note,
    /// `separatingInbox`), the planner folder's, with the years in it, for the tab of its own (while dailies are kept, `VaultState.plannerFolder`), and
    /// all the others, for the Notes tab.
    private var tabFolders: (inbox: FolderNode?, planner: FolderNode?, others: [FolderNode]) {
        let (inbox, rest) = folderTree.separatingInbox(state.inbox)
        let (planner, others) = rest.separatingFolder(state.plannerFolder)
        return (inbox, planner, others)
    }

    /// The folders the Notes tab lists.
    var sidebarFolders: [FolderNode] { tabFolders.others }
    var inboxFolderNode: FolderNode? { tabFolders.inbox }
    /// The folder the Planner tab is of, once it is in the vault (it is made with the first daily note, on the Mac).
    var plannerFolderNode: FolderNode? { tabFolders.planner }

    /// Whether the note is in the inbox's folder or one of its folders, and so is read in the Inbox tab.
    func isInInbox(_ id: String) -> Bool {
        guard case .folder(let path)? = state.inbox.place else { return false }
        return isNote(id, within: path)
    }

    /// Whether the note is the Scratchpad, and so is read in the Scratchpad tab.
    func isScratchpad(_ id: String) -> Bool { Scratchpad.note(in: index)?.id == id }

    /// Whether the note is in the planner folder or one of its folders, and so is read in the Planner tab.
    func isInPlanner(_ id: String) -> Bool { isNote(id, within: plannerFolderNode?.id) }

    private func isNote(_ id: String, within folder: String?) -> Bool {
        guard let folder, let note = index.notesByID[id] else { return false }
        return FolderPath.isWithin(note.folder, folder: folder)
    }

    // MARK: Choosing the folder

    /// The system's folder picker is up (or is to come up): from the button of a screen that has no vault yet, or from the Settings app's
    /// switch (`takeFolderRequestFromSettings`).
    var isChoosingFolder = false

    /// The system Settings app's page for NoahOS (`Settings.bundle`) has a switch, "Choose Another Folder", which cannot show a picker itself. If it
    /// was turned on, the picker comes up now and the switch is turned off again. Called when the app opens and when it comes to the front.
    func takeFolderRequestFromSettings() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.chooseFolderSettingKey) else { return }
        defaults.set(false, forKey: Self.chooseFolderSettingKey)
        isChoosingFolder = true
    }

    /// The key of that switch in `Settings.bundle/Root.plist`.
    private static let chooseFolderSettingKey = "chooseAnotherFolder"

    func choose(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error): errorMessage = error.localizedDescription
        case .success(let picked):
            let started = picked.startAccessingSecurityScopedResource()
            do {
                UserDefaults.standard.set(try VaultBookmark.make(for: picked), forKey: bookmarkKey)
                open(picked, scopeStarted: started)
            } catch {
                if started { picked.stopAccessingSecurityScopedResource() }
                errorMessage = "Could not remember the folder: \(error.localizedDescription)"
            }
        }
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        guard let (saved, stale) = try? VaultBookmark.resolve(data) else {
            errorMessage = "The saved vault folder can no longer be opened. Choose it again."
            return
        }
        let started = saved.startAccessingSecurityScopedResource()
        if stale, let fresh = try? VaultBookmark.make(for: saved) { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        open(saved, scopeStarted: started)
    }

    private func open(_ folder: URL, scopeStarted started: Bool, remembering: Bool = true) {
        stopWatching()
        url = folder
        scopeStarted = started
        savesSnapshot = false                             // what is set up now is not what the vault holds
        snapshots.reset()
        index = .empty
        lists.reset()
        settings.open(folder, startingWith: remembering ? VaultSnapshot.loadSettings(for: folder) ?? VaultState() : VaultState())    // as with the notes: the last scan's, until the file is read
        conflicts.reset()        // the first scan of a vault asks about every note
        beforeNextShow = []; pendingFolderMove = nil; reloadsWhenSettled = false   // for the vault that was open
        noteOperations.reset(); notesBeingMade = []; readers.reset()
        sidebarSelection = nil                            // the phone opens on the folders, never inside the one it was left in
        noteSelection = nil
        inboxTab = TabPlace()
        plannerTab = TabPlace()
        savesSnapshot = remembering
        endSearch()
        errorMessage = nil
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else {
            errorMessage = "NoahOS cannot read that folder. It may have been moved or deleted, or iCloud Drive may be off. Choose it again."
            stopWatching()
            url = nil
            settings.open(nil, startingWith: VaultState())
            return
        }
        if remembering {
            isScanning = true
            Task {      // what it had when it was last scanned is shown until it is scanned again, and the scan starts from it: it reads only what changed
                let snapshot = await Task.detached(priority: .userInitiated) { VaultSnapshot.load(for: folder) }.value
                guard url == folder else { return }
                if let snapshot, index.notes.isEmpty { index = snapshot }
                rescan()
            }
        } else {
            rescan()
        }
        watcher = VaultWatcher(root: folder) { [weak self] changes in
            Task { @MainActor [weak self] in self?.vaultChanged(changes) }
        }
    }

    /// The watcher saw a change: the settings file is read again if it was that, and the vault is scanned if it was anything else. (A scan asked for while a
    /// folder is being moved or a note changed waits until it is shown, `rescan`.)
    private func vaultChanged(_ changes: VaultChanges) {
        if changes.settings { settings.refresh() }
        if changes.needsScan || !changes.notes.isEmpty { rescan(priority: .utility) }
    }

    /// The scan that was held back while a folder or a note was being changed, if one was.
    func reloadIfSettled() {
        guard reloadsWhenSettled, pendingFolderMove == nil, !isOperating else { return }
        reloadsWhenSettled = false
        rescan()
    }

    private func stopWatching() {
        watcher?.stop(); watcher = nil
        scanTask?.cancel()
        conflicts.cancel()
        if scopeStarted { url?.stopAccessingSecurityScopedResource(); scopeStarted = false }
    }

    // MARK: Reading the vault

    /// Off-main re-scan of the notes; a newer one replaces the one in flight. Unchanged notes are not read again. What the person asked for (the default:
    /// opening a vault, pulling to refresh, a change they made) is scanned at once; what the system reports (a file changed, the app came forward) at
    /// `.utility`, which the phone spends less energy on, unless a scan asked for sooner is in flight. While a folder is being moved or a note changed it
    /// waits until that is shown (`reloadIfSettled`): the scan would show the disk half way.
    func rescan(priority: TaskPriority = .userInitiated) {
        if pendingFolderMove != nil || isOperating { reloadsWhenSettled = true; return }
        startScan(priority: priority)
    }

    @discardableResult
    private func startScan(priority: TaskPriority) -> Task<Void, Never>? {
        guard let root = url else { return nil }
        scanTask?.cancel()
        isScanning = true
        settings.refresh()                    // the scan does not wait for them: they are shown when they arrive
        let previous = index
        let priority = max(priority, scanPriority ?? .background)
        scanPriority = priority
        let task = Task {
            let interval = Signposts.begin("index.scan")
            defer { interval.end() }
            let result = await VaultIndexer.scan(root: root, previous: previous, conflicts: .changedOnly, priority: priority)
            guard !Task.isCancelled, url == root else { return }      // superseded by a newer scan or another vault
            scanPriority = nil
            guard !isOperating else { reloadsWhenSettled = true; return }      // the disk was caught half way through a rename, a move or a trash: not shown
            if savesSnapshot { snapshots.keep(result, unlessSameAs: index, for: root) }
            index = result
            let arriving = beforeNextShow
            beforeNextShow = []
            arriving.forEach { $0() }
            if result.folders.isEmpty, sidebarSelection == nil { sidebarSelection = .allNotes }   // a vault with no folders: its notes are all there is, as on the Mac
            isScanning = false
            scansShown += 1
            leaveWhatIsGone(from: result)
            indexChanged()
            checkConflictsIfDue(in: root)
        }
        scanTask = task
        return task
    }

    /// Every note's conflict flag, asked about in the background (`ConflictFlagCheck`) once the scan has put the notes in.
    private func checkConflictsIfDue(in root: URL) {
        conflicts.runIfDue(root: root, notes: index.notes) { [self] flags in
            guard url == root, let patched = index.applying(conflictFlags: flags) else { return }
            let shown = index
            index = patched
            if savesSnapshot { snapshots.keep(patched, unlessSameAs: shown, for: root) }
            indexChanged()
        }
    }

    /// What is made from the index is made again: the note list, and a search's results.
    private func indexChanged() {
        refreshList()
        if isSearching { searchChanged() }
    }

    /// Back out of a folder, tag or note that is not in the vault as `index` has it: it was deleted or moved, here or on another device.
    private func leaveWhatIsGone(from index: VaultIndex) {
        if let place = sidebarSelection, !place.isAvailable(in: index, inbox: state.inbox) { sidebarSelection = nil }
        if let note = noteSelection, index.notesByID[note] == nil { noteSelection = nil }
        if let gone = sidebarSteps.firstIndex(where: { !SidebarItem.folder($0).isAvailable(in: index, inbox: state.inbox) }) { sidebarSteps.removeSubrange(gone...) }
        if let place = inboxTab.folder, !place.isAvailable(in: index, inbox: state.inbox) { inboxTab.folder = nil }
        if let note = inboxTab.note, index.notesByID[note] == nil { inboxTab.note = nil }
        if let place = plannerTab.folder, !place.isAvailable(in: index, inbox: state.inbox) { plannerTab.folder = nil }
        if let note = plannerTab.note, index.notesByID[note] == nil { plannerTab.note = nil }
    }

    func isPinned(_ id: String) -> Bool { state.pins.contains(id) }

    // MARK: Changing the settings
    //
    // Each is shown at once (`VaultSettings`), and written behind it, with what another device wrote to the file meanwhile kept.

    /// Pins the note, or takes its pin away.
    func togglePin(_ id: String) { settings.update { $0.togglePin(id) } }

    /// Puts a folder's folders in name order, A to Z or Z to A.
    func sortFolders(in parent: String, names: [String], ascending: Bool) {
        settings.update { $0.sortFolders(in: parent, names: names, ascending: ascending) }
    }

    /// How the notes of a place are sorted.
    func sort(for place: SidebarItem?) -> NoteSort { state.sort(for: place) }

    func setSort(_ new: NoteSort, for place: SidebarItem?) { settings.update { $0.setSort(new, for: place) } }

    /// The headings folded in a note, which stay folded the next time it is opened (here, on the Mac, and on another device).
    func setFolds(_ keys: Set<String>, in id: String) { settings.update { $0.setFoldedHeadings(keys, in: id) } }

    /// Rolls a section of Progress up, or opens it, so that it stays so here, on the Mac and on another device.
    func toggleProgressSection(_ title: String) { settings.update { $0.toggleProgressSection(title) } }

    /// The settings changed (here, or by what another device left in the file): the list is made again, and a copy is kept for the next launch to show before
    /// the file is read.
    private func settingsChanged() {
        refreshList()
        if settings.canSave, savesSnapshot, let root = url { snapshots.keep(state, for: root) }
    }

    /// `rescan`, which returns once the index has seen the vault as it is now, even if a newer scan replaced this one meanwhile (the watcher, the
    /// app coming forward): a scan that was replaced never shows, so waiting for it alone would return before the change is in. `arriving` is run
    /// just before that index is shown, in the same step: what must change with it, so that nothing is drawn in between.
    func refreshIndex(arriving: (() -> Void)? = nil) async {
        if let arriving { beforeNextShow.append(arriving) }
        await noteOperations.untilScanned(shown: { scansShown }, current: { scanTask }, start: { startScan(priority: .userInitiated) })
    }

    /// Shows an index made from the one shown (`VaultIndexPatching`) and, in the same step, the change it brings to the vault's settings (a pin that
    /// follows its note): the list is made once, from both. The scan that follows confirms it.
    func show(patched: VaultIndex, settings change: ((inout VaultState) -> Void)? = nil) {
        index = patched
        let before = state
        if let change { settings.update(change) }
        if state == before { refreshList() }      // a change to the settings refreshes the list; without one it is refreshed here
        if isSearching { searchChanged() }
    }

    /// A list that comes out as it was is not set, so nothing that shows it is drawn again.
    private func refreshList() {
        let made = lists.groups(in: index, place: sidebarSelection, state: state)
        if made != noteGroups { noteGroups = made }
    }

    private func searchChanged() {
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

    // MARK: Opening notes

    /// Opens a note: in the Scratchpad tab if it is the Scratchpad (which shows it, `ScratchpadScreen`), in the Inbox tab if it is in the inbox's folder
    /// (`isInInbox`), in the Planner tab if it is in the planner folder (`isInPlanner`), showing the folder it is in, else in the Notes tab, showing its
    /// folder in the list beside it.
    func open(noteID id: String) {
        guard let note = index.notesByID[id] else { return }
        endSearch()
        guard !isScratchpad(id) else { return }      // the Scratchpad tab shows it
        if isInInbox(id) {
            inboxTab = TabPlace(folder: SidebarItem(containing: note), note: id)
        } else if isInPlanner(id) {
            plannerTab = TabPlace(folder: SidebarItem(containing: note), note: id)
        } else {
            sidebarSelection = SidebarItem(containing: note)
            noteSelection = id
        }
    }

    /// Follows a link in a note: to the note it names, when there is exactly one, which is returned. Other links (web, mail) are the system's to open.
    @discardableResult func follow(_ link: URL, from note: NoteRecord) -> String? {
        guard let target = WikiLinkURL.parse(link) else { return nil }
        return follow(target: target.target, fromFolder: note.folder)
    }

    /// Opens the note a link names, from a note in `folder`, when there is exactly one; its id if it opened.
    @discardableResult func follow(target: String, fromFolder folder: String) -> String? {
        guard case .found(let id) = index.resolveNote(target, from: folder) else { return nil }
        open(noteID: id)
        return id
    }

    /// Debug builds: `flag first:second` does `action(first, second)` two seconds after launch, as the person would with a tap (for the simulator).
    private func launchAction(_ flag: String, _ action: @escaping (String, String) -> Void) {
        guard let value = Self.launchValue(flag), let colon = value.firstIndex(of: ":") else { return }
        Task { try? await Task.sleep(for: .seconds(2)); action(String(value[..<colon]), String(value[value.index(after: colon)...])) }
    }

    /// `-devVault <folder>`, `-devFolder <path>`, `-devNote <path>` (`-devInboxNote` in the Inbox tab) and `-devSearch <text>` (Debug builds): open a folder, and a place in it
    /// (or its search), without the picker and the taps, for the simulator.
    static func launchValue(_ flag: String) -> String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
        #else
        return nil
        #endif
    }
}
