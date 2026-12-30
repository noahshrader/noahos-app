import Foundation

/// A note's life on disk while it is open, on either platform: loads it, tracks whether the buffer has unsaved edits, saves safely
/// (autosave, on demand, on leaving), and detects changes made to the file by anything else. The live text is the text view's own
/// string, reached through `liveText`; this class never keeps a second copy of it. Nothing is written that the person has not
/// seen the file's current bytes for (`NoteWriter`), and unsaved edits are never dropped: if the file changed under them, the
/// changes are merged by lines (`TextMerge`) when they are to different lines, and when they are not the person chooses; if they
/// cannot go in the note at all they go to a "(my edits)" copy beside it. When iCloud kept another version of the note, from a change
/// made on two devices at once, the person is asked which to keep (`NoteVersionStore`).
@MainActor @Observable final class NoteFileSession {
    enum Status: Equatable { case loading, ready, readOnly(String), failed }
    enum Conflict: Equatable { case changedOnDisk(Data), deletedOnDisk, otherVersion(ConflictingVersion) }

    /// Where the note's file is. It changes only when the note has been moved or renamed (`release(at:)`).
    private(set) var url: URL
    /// What the note is called: its file's name without the extension.
    var name: String { NotePath.title(of: url) }
    /// Called each time the buffer was written to the file (not when the file already held it), so that the index can be told of it.
    @ObservationIgnored var didSave: @MainActor () -> Void = {}
    /// Called each time the buffer was edited by the person, before it is saved.
    @ObservationIgnored var didEdit: @MainActor () -> Void = {}
    private(set) var status: Status = .loading
    /// The text of the last load from disk; the view shows it whenever `loadCount` changes. Not the live buffer.
    private(set) var text = ""
    private(set) var loadCount = 0
    private(set) var keepsPositionOnLoad = false
    /// Where a position in the buffer is after the last load, when the load was a merge that moved lines: the view puts the caret there.
    @ObservationIgnored private var positionMap: ((Int) -> Int)?
    private(set) var isDirty = false
    /// Unsaved edits, and the file was modified underneath them.
    private(set) var changedOnDisk = false
    var conflict: Conflict?
    var errorMessage: String?

    /// The buffer's text, or nil when there is no buffer (it was let go of).
    @ObservationIgnored var liveText: () -> String? = { nil }
    /// Called when a load put a note's text in `text`: with the text if it can be edited, nil if it is shown read-only.
    @ObservationIgnored var didLoad: (String?) -> Void = { _ in }
    @ObservationIgnored private var base: DiskState?
    /// Whether what is shown was not read from the file but taken from the index (`load(seededWith:)`), and the file has not yet been read to confirm it.
    @ObservationIgnored private(set) var isSeeded = false
    /// The text `base` stands for: what the note was when it was last loaded or saved, which is what a merge of the person's edits
    /// with a change made to the file elsewhere starts from (`TextMerge`). Only an editable note has one.
    @ObservationIgnored private(set) var baseText = ""
    /// Where the other versions iCloud kept of the note are found and let go; a fake in tests.
    @ObservationIgnored var versions: any NoteVersionStore = ICloudVersions()
    @ObservationIgnored private let autosave = Debouncer()
    @ObservationIgnored private var saveChain: Task<Void, Never>?     // saves run one at a time, in order
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private let notify: @MainActor (String) -> Void
    /// What is said when the system refuses the write, which is for the app to explain: how permission is given differs.
    @ObservationIgnored private let permissionMessage: String

    private static let autosaveDelay: Duration = .seconds(1.5)

    init(url: URL, permissionMessage: String, notify: @escaping @MainActor (String) -> Void) {
        self.url = url; self.permissionMessage = permissionMessage; self.notify = notify
    }

    // MARK: Loading

    /// Reads the note. `known` is what the caller already holds of the file's text (the workspace's index): it is shown at once, as if it had been read,
    /// and the file is read after it to confirm it (`reload`), so that the note is on the screen at the first frame and not after the read. Text that
    /// could not be edited as it is (it has carriage returns) is not shown that way: it waits for the read.
    func load(seededWith known: String? = nil) {
        if let known, status == .loading, case .editable(let seed) = NoteContent.decode(Data(known.utf8)) {
            adopt(.editable(seed), state: DiskState(data: Data(seed.utf8)), keepingPosition: false)
            isSeeded = true
        }
        Task { await reload(keepingPosition: false) }
    }

    /// Replaces the buffer with what is on disk. Unless `force` (the user chose to discard their edits), text typed while
    /// the file was being read is never replaced. A file that is what was seeded changes nothing: what is shown, and the caret in it, stay.
    private func reload(keepingPosition: Bool, force: Bool = false) async {
        let url = url
        let seeded = isSeeded
        isSeeded = false
        guard let (data, state) = await offMain({ NoteWriter.read(url) }) else {
            if status == .loading { status = .failed }
            return
        }
        if seeded, !force, state == base { await checkForOtherVersions(); return }
        if !force && isDirty { changedOnDisk = true; return }
        adopt(NoteContent.decode(data), state: state, keepingPosition: keepingPosition)
        await checkForOtherVersions()
    }

    /// Makes `content`, as the file holds it (`state`), the buffer's text and its baseline.
    private func adopt(_ content: NoteContent, state: DiskState, keepingPosition: Bool) {
        switch content {
        case .editable(let t): text = t; baseText = t; status = .ready; didLoad(t)
        case .readOnly(let t, let reason): text = t; baseText = ""; status = .readOnly(reason.message); didLoad(nil)
        }
        base = state
        isDirty = false; changedOnDisk = false; conflict = nil
        keepsPositionOnLoad = keepingPosition
        positionMap = nil
        loadCount += 1
    }

    // MARK: Saving

    /// The buffer was edited: it is unsaved, and will be saved soon.
    func textDidChange() {
        guard status == .ready else { return }
        isDirty = true
        scheduleAutosave()
        didEdit()
    }

    private func scheduleAutosave() {
        autosave.cancel()
        guard conflict == nil, !isHeld else { return }
        autosave.schedule(after: Self.autosaveDelay) { [weak self] in await self?.save() }
    }

    func save() async {
        autosave.cancel()
        await inSaveOrder { await self.performSave() }
    }

    private func performSave(ignoringHold: Bool = false) async {
        guard ignoringHold || !isHeld, status == .ready, isDirty, conflict == nil, let base, let snapshot = liveText() else { return }
        let data = Data(snapshot.utf8), url = url, expected = base.sha256
        isSaving = true
        let (result, stamp) = await offMain { (Result { try NoteWriter.save(data, to: url, expecting: expected) }, FileStamp(of: url)) }
        isSaving = false
        switch result {
        case .success(.saved(let state)), .success(.unchanged(let state)):
            self.base = state
            baseText = snapshot
            changedOnDisk = false
            if liveText() == snapshot { isDirty = false } else { scheduleAutosave() }   // typed more while saving
            if case .success(.saved) = result { savedStamp = stamp; didSave() }
        case .failure(SaveError.conflict(let onDisk)):
            // the file changed under the edits: changes to other lines are merged in and saved with them
            switch await mergeWithDisk() {
            case .conflict: conflict = .changedOnDisk(onDisk)
            case .unchanged, .retry: scheduleAutosave()      // the file is as it was, or kept changing: save again shortly
            case .merged: break
            }
        case .failure(SaveError.missing): conflict = .deletedOnDisk
        case .failure(SaveError.verifyFailed): errorMessage = "The note could not be saved safely, so it was left as it was."
        case .failure(let error as CocoaError) where error.code == .fileWriteNoPermission: errorMessage = permissionMessage
        case .failure(let error): errorMessage = "The note could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Changes made by something else

    /// What the file looked like right after this session's last save. The index sees that save as a change to the note, which is not one.
    private var savedStamp: FileStamp?

    /// Call when the index reports the file changed (with the `stamp` it holds of it), and when the app becomes active (with none). Calls and
    /// saves take their turns, so that two reports of the same change do not both reload the note. What the index reports of this session's
    /// own last save is not read again: the file would be read, hashed and asked about its versions after every autosave.
    func diskMayHaveChanged(indexHolds stamp: FileStamp? = nil) async {
        if let stamp, stamp == savedStamp { return }
        await inSaveOrder { await self.checkDisk() }
    }

    private func checkDisk() async {
        guard status == .ready, !isSaving, !isHeld, conflict == nil, let base else { return }
        await checkForOtherVersions()
        guard conflict == nil else { return }
        let url = url
        let (reading, exists) = await offMain { (NoteWriter.read(url), FileManager.default.fileExists(atPath: url.path)) }
        guard let (_, state) = reading else {
            if isDirty, !exists { conflict = .deletedOnDisk }      // a read that failed is not a deletion (iCloud, a moment's refusal): it is looked at again
            return
        }
        if state.sha256 == base.sha256 { self.base = state; return }      // our own save, or a touch: nothing to do
        if isDirty {
            // never replace text the user has not saved: take in what changed on other lines, and otherwise say so
            switch await mergeWithDisk() {
            case .conflict: changedOnDisk = true
            case .retry: scheduleAutosave()
            case .unchanged, .merged: break
            }
        } else { await reload(keepingPosition: true) }
    }

    /// Where a position in the buffer, from before the last load, is after it.
    func position(afterLoad old: Int) -> Int { positionMap?(old) ?? old }

    // MARK: Taking in changes made elsewhere

    /// `retry`: the buffer or the file changed again while merging, so nothing was settled either way.
    private enum Merge { case unchanged, merged, conflict, retry }

    /// The file changed under unsaved edits. If the changes are to other lines, the edits and the file are merged, the merge is written
    /// over exactly the file that was merged (`NoteWriter`'s check, as for any save), and the note shows it: it is then saved, with
    /// both sides' changes, and the person is told. Nothing is done unless the buffer is still what was merged: more typing starts
    /// again from the file, and so does typing while the merge is written (what is written is then `mine` with the changes, which the next pass takes as the baseline).
    private func mergeWithDisk() async -> Merge {
        for _ in 0..<3 {
            guard status == .ready, let base, let mine = liveText() else { return .conflict }
            let url = url, original = baseText
            guard let (data, state) = await offMain({ NoteWriter.read(url) }) else { return .conflict }
            if state == base { return .unchanged }
            guard let merged = await offMain({ Self.merged(mine, from: original, with: data) }) else { return .conflict }
            guard let now = liveText(), TextMerge.same(now, mine), self.base == base else { continue }       // typed, or saved, meanwhile
            let bytes = Data(merged.utf8), expected = state.sha256
            let written: DiskState
            switch await offMain({ Result { try NoteWriter.save(bytes, to: url, expecting: expected) } }) {
            case .success(.saved(let disk)), .success(.unchanged(let disk)): written = disk
            case .failure(SaveError.conflict): continue                                                    // it changed again
            case .failure: return .conflict
            }
            guard let after = liveText(), TextMerge.same(after, mine) else {
                // typed in (or let go of) while it was written: the file has the edits with the changes merged in, which the buffer does not. The baseline stays the file that was
                // merged with, so that the buffer is never saved over those changes (a save is refused, and merges): what was typed is a change to `mine`, and goes in the same way.
                baseText = mine
                continue
            }
            self.base = written
            baseText = merged
            isDirty = false
            changedOnDisk = false
            if !TextMerge.same(merged, mine) {
                text = merged
                didLoad(merged)
                positionMap = { TextMerge.offset($0, from: mine, to: merged) }
                keepsPositionOnLoad = true
                loadCount += 1
            }
            notify(Self.mergedNotice(url))
            return .merged
        }
        return .retry
    }

    /// Runs after the saves already started, and before any that follow, so that two do not change the base at once.
    private func inSaveOrder<T>(_ work: @escaping () async -> T) async -> T {
        let previous = saveChain
        let task = Task { await previous?.value; return await work() }
        saveChain = Task { _ = await task.value }
        return await task.value
    }

    // MARK: Versions iCloud kept

    /// If iCloud kept another version of the note, asks which to keep, one version at a time. Only when nothing is unsaved: a note
    /// being edited is dealt with once it is saved. A version with the very same bytes as the note is nothing to choose between.
    private func checkForOtherVersions() async {
        guard status == .ready, !isDirty, conflict == nil, let base else { return }
        let url = url, store = versions
        let other = await offMain { () -> ConflictingVersion? in
            let waiting = store.conflictingVersions(of: url)
            for version in waiting where DiskState(data: version.data) == base { store.resolve(version, of: url) }
            return waiting.first { DiskState(data: $0.data) != base }
        }
        guard let other, status == .ready, !isDirty, conflict == nil, self.base == base else { return }
        conflict = .otherVersion(other)
    }

    /// Keeps the note as it is and lets the version go.
    func keepThisVersion(over other: ConflictingVersion) async { await settle(other) }

    /// Replaces the note with the other version, as a save that is refused if the note changed since it was shown.
    func useOtherVersion(_ other: ConflictingVersion) async {
        guard let expected = base?.sha256 else { return }
        let url = url, data = other.data
        switch await offMain({ Result { try NoteWriter.save(data, to: url, expecting: expected) } }) {
        case .success:                      // the version is now the note itself, so loading it again settles it
            conflict = nil
            await reload(keepingPosition: false)
        case .failure(SaveError.conflict), .failure(SaveError.missing):
            conflict = nil
            errorMessage = "The note changed meanwhile, so it was left as it was."
            await reload(keepingPosition: true)
        case .failure(let error): errorMessage = "The note could not be replaced: \(error.localizedDescription)"
        }
    }

    /// Keeps the note and saves the other version beside it as a note of its own.
    func keepBoth(with other: ConflictingVersion) async {
        let url = url, data = other.data
        do {
            let copy = try await offMain { try NoteWriter.saveCopy(data, besideNoteAt: url, label: "conflicted copy") }
            notify("The other version was saved as “\(copy.lastPathComponent)”.")
            await settle(other)
        } catch { errorMessage = "The other version could not be saved as a copy: \(error.localizedDescription)" }
    }

    private func settle(_ other: ConflictingVersion) async {
        conflict = nil
        if await resolve(other) { await checkForOtherVersions() }
        else { errorMessage = "iCloud still lists the other version, so it will be offered again later." }
    }

    /// Whether iCloud no longer reports the version.
    private func resolve(_ other: ConflictingVersion) async -> Bool {
        let url = url, store = versions
        return await offMain {
            store.resolve(other, of: url)
            return !store.conflictingVersions(of: url).contains(other)
        }
    }

    // MARK: Resolving a conflict (each is the user's explicit choice)

    func keepMine(overwriting onDisk: Data) async {
        base = DiskState(data: onDisk)   // the user has now seen the disk version and chose to replace it
        if case .editable(let text) = NoteContent.decode(onDisk) { baseText = text }
        conflict = nil
        await save()
    }

    func useDiskVersion() async {
        conflict = nil
        await reload(keepingPosition: true, force: true)
    }

    func saveMineAsCopy() async {
        guard let snapshot = liveText() else { return }
        let data = Data(snapshot.utf8), url = url
        do {
            let copy = try await offMain { try NoteWriter.saveCopy(data, besideNoteAt: url) }
            notify("Your edits were saved as “\(copy.lastPathComponent)”.")
            conflict = nil
            if liveText() == snapshot { await useDiskVersion() }   // anything typed meanwhile stays as unsaved edits
        } catch { errorMessage = "Your edits could not be saved as a copy: \(error.localizedDescription)" }
    }

    // MARK: While the file moves
    //
    // A rename, a move or a trash of the note is shown at once, and the file follows (`WorkspaceStore`). Until it has, what is typed stays in the
    // buffer, nothing is saved of the session's own accord, and the file is not looked at: it is not where it will be.

    /// Whether the file is on its way somewhere (`hold`, `release`).
    private(set) var isHeld = false
    /// Edits that were left when the buffer was let go of while the file was held, to be written before it moves.
    @ObservationIgnored private var leftEdits: (data: Data, expected: String, baseText: String)?

    func hold() {
        isHeld = true
        autosave.cancel()
    }

    /// Writes the unsaved edits to the file where it still is, though it is held: the edits in the buffer, and those it left when it was let go of.
    func saveBeforeMove() async {
        await inSaveOrder {
            await self.performSave(ignoringHold: true)
            await self.writeLeftEdits()
        }
    }

    private func writeLeftEdits() async {
        guard let (data, taken, baseText) = leftEdits else { return }
        leftEdits = nil
        let url = url, notify = notify, expected = base?.sha256 ?? taken      // an edit that was saved since may have moved the baseline
        if let message = await offMain({ Self.writeOrKeepCopy(data, to: url, expecting: expected, from: baseText) }) { notify(message) }
    }

    /// The file is where it is going (`url`, or where it was if the move did not happen): what was typed since is saved there, soon.
    func release(at newURL: URL? = nil) {
        if let newURL { url = newURL }
        isHeld = false
        if leftEdits != nil { Task { await inSaveOrder { await self.writeLeftEdits() } } }      // typed after the file was written for the move, and the buffer let go of since
        else if isDirty, liveText() != nil { scheduleAutosave() }
    }

    /// The move is over: `release`, and the file is looked at again, since the links in the note itself may have been rewritten with it.
    func finishMove(at newURL: URL?) {
        release(at: newURL)
        Task { await diskMayHaveChanged() }
    }

    /// The note is gone (trashed): the buffer is let go of and nothing in it is written.
    func discard() {
        autosave.cancel()
        isDirty = false
        leftEdits = nil
        liveText = { nil }
    }

    // MARK: Leaving
    //
    // Unsaved edits are never dropped. If the note changed, vanished or could not be written, they go to a new
    // "(my edits)" note instead, and the person is told.

    /// Writes unsaved edits now, before returning. For quitting and for switching workspaces, when nothing else can run.
    func flush() {
        guard let (data, expected, baseText) = takePendingEdits() else { return }
        if let message = Self.writeOrKeepCopy(data, to: url, expecting: expected, from: baseText) { notify(message) }
    }

    /// Saves unsaved edits and lets go of the buffer, which the next note's editor takes over. The save waits for one already in
    /// flight, so that is not mistaken for someone else's change. After this the session can no longer read or write the buffer, so a
    /// late save can never pick up another note's text.
    func close() {
        let pending = saveChain
        let edits = takePendingEdits()
        liveText = { nil }
        if isHeld { leftEdits = edits ?? leftEdits; return }       // the file is moving: they are written where it is when it has moved (`saveBeforeMove`, `release`)
        guard let (data, _, _) = edits else { return }
        let url = url, notify = notify
        Task {
            await pending?.value
            guard let expected = base?.sha256 else { return }   // the in-flight save may have moved the baseline
            let baseText = self.baseText
            if let message = await offMain({ Self.writeOrKeepCopy(data, to: url, expecting: expected, from: baseText) }) { notify(message) }
        }
    }

    /// The buffer, the baseline it must still match on disk, and the text that baseline stands for, if there is anything to save. Marks
    /// the session clean.
    private func takePendingEdits() -> (data: Data, expected: String, baseText: String)? {
        autosave.cancel()
        guard status == .ready, isDirty, let base, let text = liveText() else { return nil }
        isDirty = false
        return (Data(text.utf8), base.sha256, baseText)
    }

    /// The edits and the file's text, merged by lines, when the file can be read as text and the changes are to different lines.
    nonisolated private static func merged(_ mine: String, from baseText: String, with onDisk: Data) -> String? {
        guard case .editable(let theirs) = NoteContent.decode(onDisk),
              case .merged(let merged) = TextMerge.merge(base: baseText, mine: mine, theirs: theirs) else { return nil }
        return merged
    }

    nonisolated private static func mergedNotice(_ url: URL) -> String { "Changes made elsewhere to “\(NotePath.title(of: url))” were merged with yours." }

    /// Nil when the note was written (as the edits were, or merged with what changed in the file meanwhile, which is said); otherwise
    /// what happened to the edits.
    nonisolated private static func writeOrKeepCopy(_ data: Data, to url: URL, expecting expected: String, from baseText: String) -> String? {
        let name = url.lastPathComponent
        let reason: String
        do { _ = try NoteWriter.save(data, to: url, expecting: expected); return nil }
        catch SaveError.conflict(let onDisk) {
            if let merged = merged(String(decoding: data, as: UTF8.self), from: baseText, with: onDisk),
               (try? NoteWriter.save(Data(merged.utf8), to: url, expecting: DiskState.hash(onDisk))) != nil {
                return mergedNotice(url)
            }
            reason = "“\(name)” changed on disk"
        }
        catch SaveError.missing { reason = "“\(name)” changed on disk" }
        catch { reason = "“\(name)” could not be saved (\(error.localizedDescription))" }
        do {
            let copy = try NoteWriter.saveCopy(data, besideNoteAt: url)
            return "\(reason), so your edits were saved as “\(copy.lastPathComponent)”."
        } catch {
            return "\(reason), and your latest edits could not be saved as a copy either: \(error.localizedDescription)"
        }
    }
}
