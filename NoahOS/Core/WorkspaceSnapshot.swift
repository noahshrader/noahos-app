import Foundation

/// A workspace's notes as the last scan found them (their records and the picture each one's thumbnail shows, not their text) and its settings as the last scan read them, kept between
/// launches so that a workspace opens showing its last state at once, with its folders, counts, notes and tabs, while a scan reads it again. Kept in the app's own caches, one file for each
/// workspace, never in the workspace: it is only a copy that can be lost, and a scan always has the last word. A file that cannot be read, or
/// is from another version, is as if there were none.
nonisolated enum WorkspaceSnapshot {
    private struct File: Codable {
        var version: Int
        var notes: [NoteRecord]
        var thumbnails: [String: String]
    }

    private static let version = 2
    private static let queue = DispatchQueue(label: "WorkspaceSnapshot", qos: .utility)

    static let directoryName = "WorkspaceSnapshots"
    static let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(directoryName)

    /// The index of the notes the workspace had when it was last scanned, or nil if there is no snapshot of it.
    static func load(for root: URL, in directory: URL = defaultDirectory) -> WorkspaceIndex? {
        guard let data = try? Data(contentsOf: file(for: root, in: directory)),
              let snapshot = try? JSONDecoder().decode(File.self, from: data), snapshot.version == version else { return nil }
        return WorkspaceIndexer.listing(of: snapshot.notes, thumbnails: snapshot.thumbnails)
    }

    /// Keeps the workspace's notes, and the picture each one's thumbnail shows, for the next launch, unless `shown` (what the lists have
    /// been showing, perhaps from the last snapshot) is the same. Written in the background, in the order asked; a failure only means
    /// there is no snapshot next time.
    static func save(_ index: WorkspaceIndex, unlessSameAs shown: WorkspaceIndex? = nil, for root: URL, in directory: URL = defaultDirectory) {
        queue.async {
            let notes = index.notes, thumbnails = index.thumbnails
            if let shown, shown.notes == notes, shown.thumbnails == thumbnails { return }
            let file = file(for: root, in: directory)
            guard let data = try? JSONEncoder().encode(File(version: version, notes: notes, thumbnails: thumbnails)) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// The workspace's settings as the last scan read them, or nil if none were kept. What the first screen is made of (which tabs there are, which folders
    /// are the planner's and the inbox's) is in them, so a workspace opens with them as they were, not as defaults, until the settings file is read again.
    static func loadSettings(for root: URL, in directory: URL = defaultDirectory) -> WorkspaceState? {
        (try? Data(contentsOf: file(for: root, in: directory, kind: "settings"))).flatMap { try? JSONDecoder().decode(WorkspaceState.self, from: $0) }
    }

    /// Keeps the settings the last scan read for the next launch, unless `shown` (what is being shown, perhaps from the last launch) is the same.
    /// Written in the background, in the order asked, like `save`.
    static func saveSettings(_ settings: WorkspaceState, unlessSameAs shown: WorkspaceState? = nil, for root: URL, in directory: URL = defaultDirectory) {
        queue.async {
            if shown == settings { return }
            guard let data = try? JSONEncoder().encode(settings) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file(for: root, in: directory, kind: "settings"), options: .atomic)
        }
    }

    /// Waits for what `save` and `saveSettings` have been asked to write.
    static func flush() { queue.sync {} }

    private static func file(for root: URL, in directory: URL, kind: String? = nil) -> URL {
        let name = DiskState.hash(Data(root.standardizedFileURL.path.utf8))
        return directory.appendingPathComponent(kind.map { "\(name).\($0).json" } ?? "\(name).json")
    }
}

/// Keeps a workspace's snapshot (`WorkspaceSnapshot`), its notes and its settings, without writing it for every change: a note saved every second or so while
/// it is typed in changes a record each time, and the snapshot is only a copy for the next launch. What is asked to be kept is written once nothing more
/// has been asked for `quiet` seconds, or at once on `flush` (leaving the app), and not at all if it is what was written or shown from the snapshot before.
nonisolated final class SnapshotKeeper: @unchecked Sendable {
    private let directory: URL, quiet: TimeInterval
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "SnapshotKeeper", qos: .utility)
    private var pending: (index: WorkspaceIndex, root: URL)?
    private var pendingSettings: (state: WorkspaceState, root: URL)?
    private var written: WorkspaceIndex?          // what the snapshot holds, as far as is known
    private var writtenSettings: WorkspaceState?
    private var generation = 0                // each request starts a new quiet period; only the last one writes

    init(directory: URL = WorkspaceSnapshot.defaultDirectory, quiet: TimeInterval = 5) { self.directory = directory; self.quiet = quiet }

    /// `shown` is what the lists showed before this (perhaps from the snapshot itself): the first time, it is what the snapshot is taken to hold.
    func keep(_ index: WorkspaceIndex, unlessSameAs shown: WorkspaceIndex? = nil, for root: URL) {
        lock.lock()
        if written == nil { written = shown }
        pending = (index, root)
        lock.unlock()
        scheduled()
    }

    /// The settings, in the same way.
    func keep(_ settings: WorkspaceState, unlessSameAs shown: WorkspaceState? = nil, for root: URL) {
        lock.lock()
        if writtenSettings == nil { writtenSettings = shown }
        pendingSettings = (settings, root)
        lock.unlock()
        scheduled()
    }

    /// Writes what is waiting now, and returns when it is on disk.
    func flush() {
        write(ifLatest: nil)
        WorkspaceSnapshot.flush()
    }

    /// Another workspace is open: nothing is known of what its snapshot holds, and nothing is waiting.
    func reset() {
        lock.lock(); pending = nil; pendingSettings = nil; written = nil; writtenSettings = nil; generation += 1; lock.unlock()
    }

    private func scheduled() {
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        queue.asyncAfter(deadline: .now() + quiet) { [weak self] in self?.write(ifLatest: mine) }
    }

    private func write(ifLatest mine: Int?) {
        lock.lock()
        guard mine == nil || mine == generation else { lock.unlock(); return }
        let notes = pending, settings = pendingSettings, shownNotes = written, shownSettings = writtenSettings
        pending = nil; pendingSettings = nil
        if let notes { written = notes.index }
        if let settings { writtenSettings = settings.state }
        lock.unlock()
        if let (index, root) = notes { WorkspaceSnapshot.save(index, unlessSameAs: shownNotes, for: root, in: directory) }
        if let (state, root) = settings { WorkspaceSnapshot.saveSettings(state, unlessSameAs: shownSettings, for: root, in: directory) }
    }
}
