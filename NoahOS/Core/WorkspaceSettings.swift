import Foundation
import Observation

/// The app's settings for the open workspace (`WorkspaceState`: pins, sort orders, folds, folder order), for both apps: what is shown, and the file they are kept in
/// (`.noahos/state.json`), which the devices share. A change is made to what is shown at once, and written behind it, off the main thread, in order, on top
/// of what another device wrote meanwhile (`WorkspaceStateWriter`). What a device left in the file is taken up when the workspace is opened and whenever
/// the app is told the file changed (`refresh`), but never over a change made here that the file does not have yet.
///
/// What is shown while the file is read is the copy the last scan kept (`open(_:startingWith:)`): the window does not wait for a read that can take seconds in
/// iCloud Drive. Nothing is written until the file has been read (it would replace what is in it with a copy), and a change made meanwhile is made again over
/// what the file holds. A file that cannot be read is never replaced.
@MainActor @Observable final class WorkspaceSettings {
    /// What went wrong with the file, for the app to tell the person.
    enum Trouble {
        /// It was not valid and was set aside (`setsAsideUnreadable`); the settings are the defaults.
        case reset
        /// It could not be read at all: the settings are not used or changed in this session.
        case unreadable(Error)
        case saveFailed(Error)

        var message: String {
            switch self {
            case .reset: "The app’s settings for this workspace (pins and sort orders) could not be read, so they were reset. The old file was kept beside it in .noahos."
            case .unreadable(let error): "The app’s settings for this workspace (pins and sort orders) could not be read (\(error.localizedDescription)), so they are not used or changed in this session."
            case .saveFailed(let error): "The app’s settings for this workspace could not be saved: \(error.localizedDescription)"
            }
        }
    }

    /// The settings as they are shown.
    private(set) var state = WorkspaceState() {
        didSet {
            guard state != oldValue else { return }
            version += 1
            if !isAdopting { save() }
            didChange()
        }
    }

    /// Called after `state` has changed, whatever changed it (a change made here, or what the file held being taken up).
    @ObservationIgnored var didChange: () -> Void = {}
    /// Called when the file could not be read or written.
    @ObservationIgnored var tell: (Trouble) -> Void = { _ in }
    /// False while the file is being read, and for a workspace whose file could not be read: nothing is written then.
    @ObservationIgnored private(set) var canSave = false
    /// Whether the file is being read for the workspace just opened.
    var isLoading: Bool { loading != nil }
    /// Whether every change made so far is in the file (a scenario that reads it back, quitting).
    var isIdle: Bool { writer.isIdle }

    @ObservationIgnored private let setsAsideUnreadable: Bool
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private let writer = WorkspaceStateWriter()
    /// Which reading of the file is in progress, so that a late one for a workspace that was left is ignored.
    private var loading: UUID?      // observed, so that what waits for the file (`isLoading`) can follow it
    @ObservationIgnored private var editsWhileLoading: [(inout WorkspaceState) -> Void] = []
    /// Counts the changes made, and whether the one in progress is the file's own content being taken up (which is not written back).
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var isAdopting = false

    /// `setsAsideUnreadable`: a file that is not valid JSON is moved aside and replaced (the Mac); false leaves it where it is and uses defaults
    /// without ever writing (the phone, which does not move files of the workspace about).
    init(setsAsideUnreadable: Bool) { self.setsAsideUnreadable = setsAsideUnreadable }

    // MARK: Opening

    /// A workspace is opened (nil: none): `copy` is shown at once, and the file is read behind it.
    func open(_ root: URL?, startingWith copy: WorkspaceState) {
        self.root = root
        canSave = false
        editsWhileLoading = []
        let reading = UUID()
        loading = root == nil ? nil : reading
        state = copy
        guard let root else { return }
        let writer = writer, aside = setsAsideUnreadable
        Task {
            let result = await offMain { () -> Result<(state: WorkspaceState, recovered: Bool), Error> in
                writer.flush()                      // a change still on its way to the file would otherwise be read back as old
                return Result { try WorkspaceStateFile.load(from: root, setsAsideUnreadable: aside) }
            }
            guard loading == reading else { return }       // another workspace was opened, or this one again
            finishLoading(result)
        }
    }

    private func finishLoading(_ result: Result<(state: WorkspaceState, recovered: Bool), Error>) {
        let edits = editsWhileLoading
        editsWhileLoading = []
        loading = nil
        switch result {
        case .success((let loaded, let recovered)):
            if recovered && !setsAsideUnreadable {      // not valid, and not ours to move aside: left as it is, and never written over
                state = WorkspaceState()
                tell(.unreadable(CocoaError(.fileReadCorruptFile)))
                return
            }
            writer.startFrom(loaded)
            canSave = true
            var settings = loaded
            edits.forEach { $0(&settings) }
            isAdopting = settings == loaded      // what is in the file is not written back; what was changed meanwhile is
            state = settings
            isAdopting = false
            if recovered { tell(.reset) }
        case .failure(let error):
            state = WorkspaceState()      // `canSave` stays false: the file is there but unreadable, so never replace it with defaults
            tell(.unreadable(error))
        }
    }

    // MARK: Changing

    /// Changes the settings: shown at once, and saved.
    func update(_ change: @escaping (inout WorkspaceState) -> Void) {
        if isLoading { editsWhileLoading.append(change) }      // made again once the file has been read
        var settings = state
        change(&settings)
        state = settings
    }

    /// Waits until every change made so far is in the file (quitting, and a scenario that reads the file back).
    func flush() { writer.flush() }

    /// `flush`, without the main thread waiting for it (leaving the front, where the app is kept running meanwhile).
    func flushed() async {
        let writer = writer
        await offMain { writer.flush() }
    }

    // MARK: Taking up what is in the file

    /// Reads the file again and takes up what another device changed in it, unless a change has been made here since the read began (or is waiting to
    /// be written): then the file is older than what is held. A scan, the file's watcher and the app coming to the front ask for it; none of them waits.
    func refresh() {
        guard let root, canSave else { return }
        let seen = version, wasWritten = writer.isIdle      // a file read while a save was waiting is older than the settings
        Task {
            let onDisk = await offMain { WorkspaceStateFile.onDisk(in: root) }
            guard self.root == root, let onDisk, wasWritten, version == seen else { return }
            adopt(onDisk)
        }
    }

    /// What the file holds is the settings: as another device left them, or as a save here left them with the other device's changes in it. Only when
    /// nothing is waiting to be written, so that what is only in memory is never replaced by an older file; the app's own saves, which the watcher
    /// reports too, read back as what is already held.
    private func adopt(_ onDisk: WorkspaceState) {
        guard canSave, writer.isIdle else { return }
        writer.startFrom(onDisk)
        guard onDisk != state else { return }
        isAdopting = true
        state = onDisk
        isAdopting = false
    }

    private func save() {
        guard canSave, let root else { return }
        let saved = version
        writer.save(state, to: root, onSaved: { [weak self] written in
            // what another device changed meanwhile is in the file now, and shown here, unless a change here has been made since
            Task { @MainActor in if let self, self.version == saved { self.adopt(written) } }
        }, onFailure: { [weak self] error in
            Task { @MainActor in self?.tell(.saveFailed(error)) }
        })
    }
}
