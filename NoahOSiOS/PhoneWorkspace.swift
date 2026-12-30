import SwiftUI
import UIKit
import Observation

/// The workspace folder the person picked, and what is in it: the notes, the app's settings read from the workspace (pins, sort orders,
/// folder order) and what the sidebar, the note list and the search show. The folder is chosen once with the system picker and
/// remembered as a bookmark. Everything is re-read when the app comes to the front and whenever iCloud reports a change.
/// What the phone's workspace shares with the Mac's (the index, the settings, the lists, and what the person does to the files) is `WorkspaceCore`; this is the phone's part: its
/// tabs and their places, its reader screens, and the folder picker.
@MainActor @Observable final class PhoneWorkspace: WorkspaceCore {
    /// The folders opened from the list of that choice, one inside the other: the Notes tab slides to each as it does to the first. A new choice starts again.
    var sidebarSteps: [String] = []
    /// Where the person is in a tab of one folder's own (the Inbox's, the Planner's, `FolderTabScreen`): the folder open in it, which is the tab's own (nil) or one of the folders in it, and the
    /// note open from it. Each has its own place from the Notes tab's, which it leaves as it is.
    struct TabPlace: Equatable {
        var folder: SidebarItem?
        var note: String?
    }
    var inboxTab = TabPlace()
    var plannerTab = TabPlace()
    /// The tabs of one folder's own, each with what says a note is read there.
    private var folderTabs: [(place: ReferenceWritableKeyPath<PhoneWorkspace, TabPlace>, holds: (String) -> Bool)] {
        [(\.inboxTab, isInInbox), (\.plannerTab, isInPlanner)]
    }
    /// The headings of the note lists the person has rolled up (a folder's note groups, its Folders heading), and the folders whose child folders they
    /// have hidden, which stay so the next time (`CollapsedSections`). The workspace's, not a list's: the lists of a tab's stack all keep to one answer.
    var collapsedHeadings = CollapsedSections.load(.notes) { didSet { collapsedHeadings.save() } }
    /// The note list of any place, as `noteGroups` is of the sidebar's choice: for the screens of the stack of folders opened from a list, which may hold several at once.
    func groups(for place: SidebarItem) -> [NoteGroup] { lists.groups(in: index, place: place, state: state) }

    /// What a note's row shows, as values, so that a row is drawn again when these change and not whenever the index or the settings do.
    func rowModel(of note: NoteRecord, detail: String) -> PhoneNoteRowModel {
        PhoneNoteRowModel(content: rowContent(of: note), detail: detail, isPinned: isPinned(note.id))
    }

    /// Whether the search page is up: from a screen's search field being tapped until a note is chosen from what it found or it is closed
    /// (`endSearch`).
    private(set) var isSearchActive = false

    func beginSearch() { isSearchActive = true }

    /// Closes the search page: its text goes.
    func endSearch() {
        searchText = ""
        isSearchActive = false
    }

    /// The note just made, which the editor puts the caret in when it opens.
    var noteToFocus: String?

    /// When the app last stopped being active: nil while it is, and before it ever was (a launch scans on its own).
    @ObservationIgnored private var resignedAt: Date?
    /// How long the app can be away (the notification shade, the app switcher, a call) without a writer that is not announced having had time to change the workspace.
    @ObservationIgnored var briefAbsence: TimeInterval = 30      // (a scenario shortens it)

    /// Whether the app has come back from a stay long enough that the workspace is scanned again. Not after a launch, whose own scan is on its way, and not after a moment away.
    private var wasAwayLongEnoughToScan: Bool {
        resignedAt.map { Date().timeIntervalSince($0) >= briefAbsence } ?? false
    }

    /// The notes open in the reader screens (`OpenReaders`).
    @ObservationIgnored let readers = OpenReaders()

    init() {
        super.init(setsAsideUnreadable: false, place: nil)      // the phone does not move a file of the workspace aside, and opens on the folders
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resignedAt = Date()
                self.snapshots.flush()
                BackgroundWork.keepRunning("settings") { await self.settings.flushed() }      // a pin or a sort just changed is in the file before the app is suspended
            }
        }
        NotificationCenter.default.addObserver(forName: PlatformApp.didBecomeActive, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.wasAwayLongEnoughToScan { self.reload(priority: .utility) }   // changes made by a writer that skips file coordination are not announced
                self.resignedAt = nil
                self.settings.refresh()           // and another device may have changed the settings while this app was in the background
            }
        }
        #if DEBUG
        if openDebugLaunchWorkspace() { return }
        #endif
        restore()
    }

    /// Which lines of the sidebar (its headings and folders, by the sidebar's own names for them) the person left open, if they have opened
    /// or closed one. Kept on this device for this workspace (the Mac keeps its own in the workspace's settings: `AUDIT-PLAN.md` I2).
    var savedSidebarExpansion: Set<String>? {
        workspaceURL.flatMap { UserDefaults.standard.stringArray(forKey: Self.expansionKey($0)) }.map(Set.init)
    }

    func saveSidebarExpansion(_ lines: Set<String>) {
        if let root = workspaceURL { UserDefaults.standard.set(lines.sorted(), forKey: Self.expansionKey(root)) }
    }

    private static func expansionKey(_ workspace: URL) -> String { "sidebarExpansion:\(workspace.path)" }

    /// The workspace's folders as the Notes tab lists them (`WorkspaceState.sidebarSections`): the planner's and the inbox's have screens of their own, and are left out.
    var sidebarFolders: [FolderNode] { state.sidebarSections(of: folderTree).others }

    /// The planner's folder, with the years in it: the Planner tab's, once it is in the workspace (it is made with the first daily note, on the Mac) and while dailies are kept.
    var plannerFolderNode: FolderNode? { state.sidebarSections(of: folderTree).planner }

    /// Whether the note is in the planner's folder or one of its years, and so is read in the Planner tab.
    func isInPlanner(_ id: String) -> Bool {
        guard let planner = state.plannerFolder, let note = index.notesByID[id] else { return false }
        return FolderPath.isWithin(note.folder, folder: planner)
    }

    /// The inbox's folder, with the folders in it: the Inbox's, in More.
    var inboxFolderNode: FolderNode? { state.sidebarSections(of: folderTree).inbox }

    /// Whether the note is in the inbox's folder or one of its folders, and so is read in the Inbox, in More.
    func isInInbox(_ id: String) -> Bool {
        guard case .folder(let path)? = state.inbox.place, let note = index.notesByID[id] else { return false }
        return FolderPath.isWithin(note.folder, folder: path)
    }

    // MARK: Choosing the folder

    /// The system's folder picker is up (or is to come up): from the button of a screen that has no workspace yet, or from the Settings app's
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

    private func restore() {
        guard let (saved, started) = remembered() else { return }
        open(saved, scopeStarted: started)
    }

    override func open(_ folder: URL, scopeStarted started: Bool, remembering: Bool = true) {
        readers.flush()                                   // while the old workspace is still accessible
        beginOpening(folder, scopeStarted: started, remembering: remembering)
        readers.reset()
        sidebarSelection = nil                            // the phone opens on the folders, never inside the one it was left in
        noteSelection = nil
        for tab in folderTabs { self[keyPath: tab.place] = TabPlace() }
        endSearch()
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else {
            closeWorkspace()
            errorMessage = "NoahOS cannot read that folder. It may have been moved or deleted, or iCloud Drive may be off. Choose it again."
            return
        }
        if remembering { startFirstScan() } else { reload() }
        startWatching()
    }

    // MARK: What the core asks of the phone

    /// A scan is shown: what the person had open and is gone (a folder, a tag or a note deleted or moved, here or on another device) is left.
    override func showScanned(_ result: WorkspaceIndex) {
        adopt(result)
        if result.folders.isEmpty, sidebarSelection == nil { sidebarSelection = .allNotes }   // a workspace with no folders: its notes are all there is, as on the Mac
        leaveWhatIsGone(from: result)
        refreshList()
    }

    /// Back out of a folder, tag or note that is not in the workspace as `index` has it: it was deleted or moved, here or on another device.
    private func leaveWhatIsGone(from index: WorkspaceIndex) {
        if let place = sidebarSelection, !place.isAvailable(in: index, inbox: state.inbox) { sidebarSelection = nil }
        if let note = noteSelection, index.notesByID[note] == nil { noteSelection = nil }
        for tab in folderTabs {
            if let place = self[keyPath: tab.place].folder, !place.isAvailable(in: index, inbox: state.inbox) { self[keyPath: tab.place].folder = nil }
            if let note = self[keyPath: tab.place].note, index.notesByID[note] == nil { self[keyPath: tab.place].note = nil }
        }
        if let gone = sidebarSteps.firstIndex(where: { !SidebarItem.folder($0).isAvailable(in: index, inbox: state.inbox) }) { sidebarSteps.removeSubrange(gone...) }
    }

    override func sidebarSelectionChanged() {
        sidebarSteps = []
        super.sidebarSelectionChanged()
    }

    /// The folder's notes moved, or went: the screens open on them follow, as they do for a note renamed.
    override func relocateOpenNotes(_ newID: @escaping (String) -> String?) {
        var moves: [String: String] = [:], gone: Set<String> = []
        for id in readers.ids {
            if let new = newID(id) { if new != id { moves[id] = new } } else { gone.insert(id) }
        }
        if !moves.isEmpty { openNotesMoved(moves) }
        if !gone.isEmpty { openNotesLeft(gone, neighbour: nil) }
    }

    override func openSessions(of id: String) -> [NoteFileSession] { readers.sessions(of: id) }

    override func saveOpenNotes(held: [NoteFileSession] = []) async { await readers.saveAll(held: held) }

    override func openNotesMoved(_ moves: [String: String]) {
        readers.moved(moves)
        super.openNotesMoved(moves)
        for tab in folderTabs {      // a note that left a tab's folder is not open there
            if let note = self[keyPath: tab.place].note, let new = moves[note] { self[keyPath: tab.place].note = tab.holds(new) ? new : nil }
        }
    }

    /// No selection names a note that is gone.
    override func openNotesLeft(_ ids: Set<String>, neighbour: String?) {
        super.openNotesLeft(ids, neighbour: nil)
        for tab in folderTabs { if let note = self[keyPath: tab.place].note, ids.contains(note) { self[keyPath: tab.place].note = nil } }
        if let note = noteToFocus, ids.contains(note) { noteToFocus = nil }
    }

    override var trashVerb: String { "deleted" }

    override var bookmarkKey: String { "workspaceBookmark" }

    // MARK: Changing the settings
    //
    // Each is shown at once (`WorkspaceSettings`), and written behind it, with what another device wrote to the file meanwhile kept.

    // MARK: Opening notes

    /// Opens a note: in More if it is the Scratchpad (which shows it, `ScratchpadScreen`), in the tab of a folder's own it is in (the inbox's, `isInInbox`, in More, or the
    /// planner's, `isInPlanner`), showing the folder it is in, else in the Notes tab, showing its folder in the list beside it; `inPlace`, over the folder open there, which stays.
    /// (`PhoneNavigation.show` shows the tab.)
    override func open(noteID id: String, heading: String? = nil, focus: Bool = false, inPlace: Bool = false) {
        guard let note = index.notesByID[id] else { return }
        endSearch()
        if focus { noteToFocus = id }
        guard !isScratchpad(id) else { return }      // its screen shows it
        if let tab = folderTabs.first(where: { $0.holds(id) }) {
            if inPlace { self[keyPath: tab.place].note = id } else { self[keyPath: tab.place] = TabPlace(folder: SidebarItem(containing: note), note: id) }
        } else if inPlace {
            noteSelection = id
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
}
