import SwiftUI
import Observation

enum SidebarItem: Hashable {
    case allNotes
    case folder(String)
    case tag(String)
}

enum NoteSort: String, CaseIterable, Identifiable {
    case modified = "Date Modified"
    case created = "Date Created"
    case title = "Title"
    var id: String { rawValue }

    /// The date a row shows and a section groups by.
    func date(of note: NoteRecord) -> Date { self == .created ? note.created : note.modified }
}

@MainActor @Observable final class VaultStore {
    private(set) var vaultURL: URL?
    private(set) var index = VaultIndex.empty
    private(set) var isIndexing = false
    var errorMessage: String?
    var isPickingFolder = false
    var sidebarSelection: SidebarItem? = .allNotes { didSet { refreshList() } }
    var noteSelection: String? { didSet { if noteSelection != oldValue { openEditor() } } }
    /// The open note's editor. Lives here, not in a view, so unsaved edits survive the note disappearing from the list.
    private(set) var editor: NoteEditor?
    /// A message the user must see (for example, edits that were rescued into a copy).
    var notice: String?
    var sort: NoteSort = .modified { didSet { refreshList() } }
    /// The note list for the current sidebar selection and sort, computed once per change rather than on every redraw.
    private(set) var noteGroups: [NoteGroup] = []

    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var reindexTask: Task<Void, Never>?
    /// A bookmark keeps the access it was created with. Folders chosen while the app was read-only (key "vaultBookmark")
    /// stay read-only and would refuse every save, so they are not reused: the person chooses the folder once more.
    private let bookmarkKey = "vaultBookmark.readWrite"
    private let readOnlyBookmarkKey = "vaultBookmark"

    init() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.editor?.flush() }
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let editor = self?.editor { Task { await editor.save() } } }   // leaving for another app: persist now
        }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let editor = self?.editor { Task { await editor.diskMayHaveChanged() } } }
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
            let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(data, forKey: bookmarkKey)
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
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            errorMessage = "The saved vault folder can no longer be opened. Choose it again."
            return
        }
        guard url.startAccessingSecurityScopedResource() else { errorMessage = "macOS did not grant access to the saved vault folder."; return }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        open(url)
    }

    func open(_ url: URL) {
        watcher?.stop(); watcher = nil
        editor?.flush()                                  // while the old vault is still accessible
        if let old = scopedURL, old != url { old.stopAccessingSecurityScopedResource() }
        scopedURL = url
        vaultURL = url
        index = .empty
        sidebarSelection = .allNotes
        noteSelection = nil
        errorMessage = nil
        reload()
        watcher = VaultWatcher(root: url) { [weak self] in
            Task { @MainActor [weak self] in self?.reload() }
        }
    }

    /// Off-main full re-scan. A newer reload cancels the one in flight; unchanged notes reuse their parsed tags.
    /// Selections are keyed by relative path, so they survive a re-scan.
    func reload() {
        guard let root = vaultURL else { return }
        reindexTask?.cancel()
        isIndexing = true
        let previous = index
        reindexTask = Task {
            let scan = Task.detached(priority: .userInitiated) {
                VaultIndexer.build(root: root, previous: previous, isCancelled: { Task.isCancelled })
            }
            let result = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            guard !Task.isCancelled, vaultURL == root else { return }   // superseded by a newer reload or another vault
            index = result
            isIndexing = false
            // a note that vanished from disk closes, unless its editor still holds unsaved edits the user must decide about
            if let sel = noteSelection, result.notesByID[sel] == nil, !(editor?.noteID == sel && editor?.isDirty == true) { noteSelection = nil }
            switch sidebarSelection {
            case .folder(let path)? where !Self.containsFolder(result.folders, path): sidebarSelection = .allNotes
            case .tag(let t)? where !result.tags.contains(where: { $0.name == t }): sidebarSelection = .allNotes
            default: refreshList()
            }
        }
    }

    private static func containsFolder(_ nodes: [FolderNode], _ path: String) -> Bool {
        nodes.contains { $0.id == path || ($0.children.map { containsFolder($0, path) } ?? false) }
    }

    // MARK: What the lists show

    var selectedNote: NoteRecord? { noteSelection.flatMap { index.notesByID[$0] } }

    var sidebarTitle: String {
        switch sidebarSelection {
        case .allNotes, nil: "All Notes"
        case .folder(let path): path.split(separator: "/").last.map(String.init) ?? path
        case .tag(let t): "#" + t
        }
    }

    /// True when the list already shows a single folder, so rows needn't repeat the folder name.
    var isFolderView: Bool { if case .folder = sidebarSelection { true } else { false } }

    private func openEditor() {
        editor?.close()                                  // switching notes saves; it never discards
        guard let id = noteSelection, let root = vaultURL else { editor = nil; return }
        let editor = NoteEditor(
            noteID: id, url: root.appendingPathComponent(id),
            environment: { [weak self] in (self?.index ?? .empty, (id as NSString).deletingLastPathComponent) },
            notify: { [weak self] message in self?.notice = [self?.notice, message].compactMap { $0 }.joined(separator: "\n\n") })
        self.editor = editor
        editor.load()
    }

    private func refreshList() {
        let base: [NoteRecord]
        switch sidebarSelection {
        case .allNotes, nil: base = index.notes
        case .folder(let path): base = index.notes.filter { $0.folder == path || $0.folder.hasPrefix(path + "/") }
        case .tag(let t): base = index.notes.filter { $0.tags.contains(t) }
        }
        guard sort != .title else {
            noteGroups = [NoteGroup(title: "", notes: base.sorted { naturalOrder($0.title, $1.title) })]
            return
        }
        // Apple Notes style date sections; the newest first, so a title can only repeat if sorting and bucketing disagree (they do not)
        let now = Date()
        var groups: [NoteGroup] = []
        for note in base.sorted(by: { sort.date(of: $0) > sort.date(of: $1) }) {
            let title = DateBuckets.title(for: sort.date(of: note), now: now)
            if groups.last?.title == title { groups[groups.count - 1].notes.append(note) }
            else { groups.append(NoteGroup(title: title, notes: [note])) }
        }
        noteGroups = groups
    }
}

struct NoteGroup: Identifiable {
    var id: String { title }
    let title: String
    var notes: [NoteRecord]
}
