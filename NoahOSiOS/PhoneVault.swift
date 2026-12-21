import SwiftUI
import Observation

/// The vault folder the person picked, and what is in it: the notes, the app's settings read from the vault (pins, sort orders,
/// folder order) and what the sidebar, the note list and the search show. The folder is chosen once with the system picker and
/// remembered as a bookmark. Everything is re-read when the app comes to the front and whenever iCloud reports a change.
/// What is written to the vault from here is the notes the person edits (`NoteFileSession`), and the pins and sort orders in the app's settings
/// (`.noahos/state.json`: pins and sort orders, `changeSettings`, and a deleted note's pin going with it); the rest of the settings are not written from the phone
/// until 5.4 settles how the devices share them.
@MainActor @Observable final class PhoneVault {
    private(set) var url: URL?
    private(set) var index = VaultIndex.empty
    private(set) var isScanning = false
    var errorMessage: String?
    /// Something to tell the person that is not an error of the vault: edits that went to a copy beside their note.
    var notice: String?
    /// The app's settings for this vault, as the last scan found them.
    private(set) var state = VaultState()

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
    /// Saves what is typed in the open note; set by its screen. A rename saves first, as on the Mac.
    @ObservationIgnored var saveOpenNote: () async -> Void = {}

    @ObservationIgnored private var scopeStarted = false
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private let conflicts = ConflictFlagCheck()
    /// What `refreshIndex(arriving:)` was given, run by the next scan just before it is shown.
    @ObservationIgnored private var beforeNextShow: [() -> Void] = []
    /// A folder is being moved or renamed (`relocate`), and a change the watcher saw meanwhile is to be scanned once it is shown.
    @ObservationIgnored var isMovingFolder = false
    @ObservationIgnored private var rescansAfterFolderMove = false
    /// The priority of the scan in flight, which a quieter request for another does not lower.
    @ObservationIgnored private var scanPriority: TaskPriority?
    private let bookmarkKey = "vaultBookmark"
    /// Whether the scanned index is kept for the next launch (`VaultSnapshot`): not for the disposable vaults of the debug scenarios, which start the same every time.
    @ObservationIgnored private var savesSnapshot = true

    init() {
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
        NotificationCenter.default.addObserver(forName: PlatformApp.didBecomeActive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rescan(priority: .utility) }   // changes made by a writer that skips file coordination are not announced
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
    /// or closed one. Kept on this device for this vault, since the phone writes nothing to the vault.
    var savedSidebarExpansion: Set<String>? {
        url.flatMap { UserDefaults.standard.stringArray(forKey: Self.expansionKey($0)) }.map(Set.init)
    }

    func saveSidebarExpansion(_ lines: Set<String>) {
        if let url { UserDefaults.standard.set(lines.sorted(), forKey: Self.expansionKey(url)) }
    }

    private static func expansionKey(_ vault: URL) -> String { "sidebarExpansion:\(vault.path)" }

    /// The sidebar's folders, in the order the vault's settings give them.
    var folderTree: [FolderNode] { state.ordered(index.folders) }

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
        index = .empty
        lists.reset()
        state = remembering ? VaultSnapshot.loadSettings(for: folder) ?? VaultState() : VaultState()    // as with the notes: the last scan's, until the file is read again
        conflicts.reset()        // the first scan of a vault asks about every note
        beforeNextShow = []; isMovingFolder = false; rescansAfterFolderMove = false   // for the vault that was open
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
            guard changes.needsScan || !changes.notes.isEmpty else { return }      // settings alone: nothing here to scan for yet
            Task { @MainActor [weak self] in self?.vaultChanged() }
        }
    }

    /// The watcher saw a change. While a folder is being moved it is scanned once the move is shown, so that the disk half moved is never shown.
    private func vaultChanged() {
        if isMovingFolder { rescansAfterFolderMove = true } else { rescan(priority: .utility) }
    }

    /// The folder is where it is going, or is not going: what the watcher saw meanwhile is scanned now.
    func endFolderMove() {
        isMovingFolder = false
        if rescansAfterFolderMove { rescansAfterFolderMove = false; rescan(priority: .utility) }
    }

    private func stopWatching() {
        watcher?.stop(); watcher = nil
        scanTask?.cancel()
        conflicts.cancel()
        if scopeStarted { url?.stopAccessingSecurityScopedResource(); scopeStarted = false }
    }

    // MARK: Reading the vault

    /// Off-main re-scan of the notes and the settings; a newer one replaces the one in flight. Unchanged notes are not read again. What the
    /// person asked for (the default: opening a vault, pulling to refresh, a change they made) is scanned at once; what the system reports
    /// (a file changed, the app came forward) at `.utility`, which the phone spends less energy on, unless a scan asked for sooner is in flight.
    func rescan(priority: TaskPriority = .userInitiated) {
        guard let root = url else { return }
        scanTask?.cancel()
        isScanning = true
        let previous = index
        let priority = max(priority, scanPriority ?? .background)
        scanPriority = priority
        scanTask = Task {
            let interval = Signposts.begin("index.scan")
            defer { interval.end() }
            async let settings = Task.detached { try? VaultStateFile.load(from: root, setsAsideUnreadable: false).state }.value
            let result = await VaultIndexer.scan(root: root, previous: previous, conflicts: .changedOnly, priority: priority)
            let loaded = await settings
            guard !Task.isCancelled, url == root else { return }
            scanPriority = nil
            if savesSnapshot { VaultSnapshot.save(result, unlessSameAs: index, for: root) }
            index = result
            if let loaded {
                if savesSnapshot { VaultSnapshot.saveSettings(loaded, unlessSameAs: state, for: root) }
                if loaded != state { state = loaded }      // settings that are as they were are not set: nothing that reads them is drawn again
            }
            let arriving = beforeNextShow
            beforeNextShow = []
            arriving.forEach { $0() }
            if result.folders.isEmpty, sidebarSelection == nil { sidebarSelection = .allNotes }   // a vault with no folders: its notes are all there is, as on the Mac
            isScanning = false
            leaveWhatIsGone(from: result)
            indexChanged()
            checkConflictsIfDue(in: root)
        }
    }

    /// Every note's conflict flag, asked about in the background (`ConflictFlagCheck`) once the scan has put the notes in.
    private func checkConflictsIfDue(in root: URL) {
        conflicts.runIfDue(root: root, notes: index.notes) { [self] flags in
            guard url == root, let patched = index.applying(conflictFlags: flags) else { return }
            let shown = index
            index = patched
            if savesSnapshot { VaultSnapshot.save(patched, unlessSameAs: shown, for: root) }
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

    /// Pins the note, or takes its pin away.
    func togglePin(_ id: String) { changeSettings("The pin could not be changed") { $0.togglePin(id) } }

    /// Puts a folder's folders in name order, A to Z or Z to A.
    func sortFolders(in parent: String, names: [String], ascending: Bool) {
        changeSettings("The order could not be changed") { $0.sortFolders(in: parent, names: names, ascending: ascending) }
    }

    /// How the notes of a place are sorted.
    func sort(for place: SidebarItem?) -> NoteSort { state.sort(for: place) }

    /// The headings folded in a note, which stay folded the next time it is opened (here, on the Mac, and on another device).
    func setFolds(_ keys: Set<String>, in id: String) {
        changeSettings("The folded headings could not be saved") { $0.setFoldedHeadings(keys, in: id) }
    }

    /// Rolls a section of Progress up, or opens it: at once, and in the vault's settings, so that it stays so here, on the Mac and on another device.
    func toggleProgressSection(_ title: String) {
        let change: @Sendable (inout VaultState) -> Void = { $0.toggleProgressSection(title) }
        change(&state)
        changeSettings("The section could not be rolled up", change)
    }

    func setSort(_ new: NoteSort, for place: SidebarItem?) {
        changeSettings("The sort could not be changed") { $0.setSort(new, for: place) }
    }

    /// The phone's changes to `.noahos/state.json` (pins and sort orders; apart from `delete`, which takes a deleted note's pin out) are made
    /// to the file as it is on disk now (`VaultStateFile.update`), so that nothing the Mac changed since the last scan is lost, and never
    /// to a file that cannot be read. The list is made again from what was written.
    private func changeSettings(_ failure: String, _ change: @escaping @Sendable (inout VaultState) -> Void) {
        guard let root = url else { return }
        Task {
            do {
                let written = try await Task.detached(priority: .userInitiated) { try VaultStateFile.update(in: root, change) }.value
                guard url == root else { return }
                if written != state { state = written }
                refreshList()
            } catch {
                notice = "\(failure): \(error.localizedDescription)"
            }
        }
    }

    /// `rescan`, which returns once the index has seen the vault as it is now, even if a newer scan replaced this one meanwhile (the watcher, the
    /// app coming forward): a scan that was replaced never shows, so waiting for it alone would return before the change is in. `arriving` is run
    /// just before that index is shown, in the same step: what must change with it, so that nothing is drawn in between.
    func refreshIndex(arriving: (() -> Void)? = nil) async {
        if let arriving { beforeNextShow.append(arriving) }
        rescan()
        while let task = scanTask {
            await task.value
            if scanTask == task { return }
        }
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
