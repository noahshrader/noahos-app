import SwiftUI
import UIKit
import Observation

/// The vault folder the person picked, and what is in it: the notes, the app's settings read from the vault (pins, sort orders,
/// folder order) and what the sidebar, the note list and the search show. The folder is chosen once with the system picker and
/// remembered as a bookmark. Everything is re-read when the app comes to the front and whenever iCloud reports a change.
/// What the phone's vault shares with the Mac's (the index, the settings, the lists, and what the person does to the files) is `VaultCore`; this is the phone's part: its
/// tabs and their places, its reader screens, and the folder picker.
@MainActor @Observable final class PhoneVault: VaultCore {
    /// The folders opened from the list of that choice, one inside the other: the Notes tab slides to each as it does to the first. A new choice starts again.
    var sidebarSteps: [String] = []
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
    /// The note list of any place, as `noteGroups` is of the sidebar's choice: for the screens of a tab of one folder, which may hold several at once.
    func groups(for place: SidebarItem) -> [NoteGroup] { lists.groups(in: index, place: place, state: state) }

    /// What a note's row shows, as values, so that a row is drawn again when these change and not whenever the index or the settings do.
    func rowModel(of note: NoteRecord, detail: String, symbol: String? = nil, canPin: Bool = true) -> NoteRowModel {
        NoteRowModel(note: note, detail: detail, isPinned: isPinned(note.id), canPin: canPin,
                     thumbnail: vaultURL.flatMap { root in index.thumbnailAttachment(for: note.id).map { root.appendingPathComponent($0) } }, symbol: symbol)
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
    /// How long the app can be away (the notification shade, the app switcher, a call) without a writer that is not announced having had time to change the vault.
    @ObservationIgnored var briefAbsence: TimeInterval = 30      // (a scenario shortens it)

    /// Whether the app has come back from a stay long enough that the vault is scanned again. Not after a launch, whose own scan is on its way, and not after a moment away.
    private var wasAwayLongEnoughToScan: Bool {
        resignedAt.map { Date().timeIntervalSince($0) >= briefAbsence } ?? false
    }

    /// The notes open in the reader screens (`OpenReaders`).
    @ObservationIgnored let readers = OpenReaders()

    init() {
        super.init(setsAsideUnreadable: false, place: nil)      // the phone does not move a file of the vault aside, and opens on the folders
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
        if openDebugLaunchVault() { return }
        #endif
        restore()
    }

    /// Where the embedded files of a note in `folder` are: found in the vault's index, read from where the vault is.
    func embedSource(forNoteIn folder: String) -> EmbedSource? {
        guard let root = vaultURL else { return nil }
        return EmbedSource(root: root) { [weak self] ref in
            self.flatMap { EmbedResolver.locate(ref, noteFolder: folder, index: $0.index) }
        }
    }

    /// Which lines of the sidebar (its headings and folders, by the sidebar's own names for them) the person left open, if they have opened
    /// or closed one. Kept on this device for this vault (the Mac keeps its own in the vault's settings: `AUDIT-PLAN.md` I2).
    var savedSidebarExpansion: Set<String>? {
        vaultURL.flatMap { UserDefaults.standard.stringArray(forKey: Self.expansionKey($0)) }.map(Set.init)
    }

    func saveSidebarExpansion(_ lines: Set<String>) {
        if let root = vaultURL { UserDefaults.standard.set(lines.sorted(), forKey: Self.expansionKey(root)) }
    }

    private static func expansionKey(_ vault: URL) -> String { "sidebarExpansion:\(vault.path)" }

    /// The vault's folders as the tabs show them (`VaultState.sidebarSections`): the Notes tab lists the others, the Inbox tab the inbox's, with the
    /// folders in it, and the Planner tab the planner folder's, once it is in the vault (it is made with the first daily note, on the Mac).
    private var tabFolders: (inbox: FolderNode?, planner: FolderNode?, others: [FolderNode]) { state.sidebarSections(of: folderTree) }
    var sidebarFolders: [FolderNode] { tabFolders.others }
    var inboxFolderNode: FolderNode? { tabFolders.inbox }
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
            if let problem = remember(picked) {
                if started { picked.stopAccessingSecurityScopedResource() }
                errorMessage = problem
            } else {
                open(picked, scopeStarted: started)
            }
        }
    }

    private func restore() {
        guard let (saved, started) = remembered() else { return }
        open(saved, scopeStarted: started)
    }

    func open(_ folder: URL, scopeStarted started: Bool, remembering: Bool = true) {
        readers.flush()                                   // while the old vault is still accessible
        beginOpening(folder, scopeStarted: started, remembering: remembering)
        readers.reset()
        sidebarSelection = nil                            // the phone opens on the folders, never inside the one it was left in
        noteSelection = nil
        inboxTab = TabPlace()
        plannerTab = TabPlace()
        endSearch()
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else {
            closeVault()
            errorMessage = "NoahOS cannot read that folder. It may have been moved or deleted, or iCloud Drive may be off. Choose it again."
            return
        }
        if remembering { startFirstScan() } else { reload() }
        startWatching()
    }

    // MARK: What the core asks of the phone

    /// A scan is shown: what the person had open and is gone (a folder, a tag or a note deleted or moved, here or on another device) is left.
    override func showScanned(_ result: VaultIndex) {
        adopt(result)
        if result.folders.isEmpty, sidebarSelection == nil { sidebarSelection = .allNotes }   // a vault with no folders: its notes are all there is, as on the Mac
        leaveWhatIsGone(from: result)
        refreshList()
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
        if let note = inboxTab.note, let new = moves[note] { inboxTab.note = isInInbox(new) ? new : nil }          // a note that left a tab's folder is not open there
        if let note = plannerTab.note, let new = moves[note] { plannerTab.note = isInPlanner(new) ? new : nil }
    }

    /// No selection names a note that is gone.
    override func openNotesLeft(_ ids: Set<String>, neighbour: String?) {
        super.openNotesLeft(ids, neighbour: nil)
        if let note = inboxTab.note, ids.contains(note) { inboxTab.note = nil }
        if let note = plannerTab.note, ids.contains(note) { plannerTab.note = nil }
        if let note = noteToFocus, ids.contains(note) { noteToFocus = nil }
    }

    override var trashVerb: String { "deleted" }

    override var bookmarkKey: String { "vaultBookmark" }

    // MARK: Changing the settings
    //
    // Each is shown at once (`VaultSettings`), and written behind it, with what another device wrote to the file meanwhile kept.

    // MARK: Opening notes

    /// Opens a note: in the Scratchpad tab if it is the Scratchpad (which shows it, `ScratchpadScreen`), in the Inbox tab if it is in the inbox's folder
    /// (`isInInbox`), in the Planner tab if it is in the planner folder (`isInPlanner`), showing the folder it is in, else in the Notes tab, showing its
    /// folder in the list beside it.
    override func open(noteID id: String, heading: String? = nil, focus: Bool = false) {
        guard let note = index.notesByID[id] else { return }
        endSearch()
        if focus { noteToFocus = id }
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
}
