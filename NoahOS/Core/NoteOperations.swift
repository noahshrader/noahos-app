import Foundation

/// The notes that have an operation on the way to disk, which the screen already shows as done: the ids each is about (a rename's old and new), and
/// the order the file work is done in. While any is on the way a scan is held back (it would show the disk half way) and a folder is not moved. One for each
/// store (`WorkspaceStore`, `PhoneWorkspace`), which decide what to show and what follows it; this is what they share.
@MainActor final class NoteOperations {
    private var inFlight: [UUID: Set<String>] = [:]
    /// The file work last asked for: the next waits for it, so that the disk is as the index it goes by says (a rewrite of links reads the notes where
    /// that index has them).
    private var lastWork: Task<Void, Never>?
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Counts the workspaces opened (`reset`): what was asked for under an earlier count is of a workspace that is no longer shown, and shows nothing of itself (`isCurrent`).
    private(set) var epoch = 0
    func isCurrent(_ epoch: Int) -> Bool { self.epoch == epoch }

    /// Whether an operation is on the way.
    var isOperating: Bool { !inFlight.isEmpty }
    func isBusy(_ id: String) -> Bool { inFlight.values.contains { $0.contains(id) } }

    func begin(_ ids: Set<String>) -> UUID {
        let token = UUID()
        inFlight[token] = ids
        return token
    }

    /// An operation's file work is done: when none is left, what waited for them goes on.
    func end(_ token: UUID) {
        guard inFlight.removeValue(forKey: token) != nil else { return }      // not one of this workspace's: it was reset
        if inFlight.isEmpty { resumeWaiting() }
    }

    /// Another workspace is open: what was on the way is of the one that was left, and what waited for it goes on.
    func reset() {
        epoch += 1
        inFlight = [:]
        lastWork = nil
        resumeWaiting()
    }

    private func resumeWaiting() {
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
    }

    /// Has the file work of an operation done after the file work of those asked for before it, each shown as done when it was asked for.
    @discardableResult
    func queue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = lastWork
        let task = Task { await before?.value; await work() }
        lastWork = task
        return task
    }

    /// Returns when no operation is on the way.
    func settled() async {
        guard isOperating else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Starts a scan (`start`) and returns once the index shown has seen the workspace as it is now, even if a newer scan replaced this one meanwhile: a scan that was
    /// replaced, or that landed during a note's file work, is never shown, so waiting for it alone would return before the change is in. `shown` counts the scans
    /// shown and `current` is the scan in flight. Both stores wait this way (a rename that returned before its scan had landed was `AUDIT-PLAN.md` C1).
    func untilScanned(shown: () -> Int, current: () -> Task<Void, Never>?, start: () -> Task<Void, Never>?) async {
        await settled()                         // the disk is not as it will be while a note is being moved, trashed or made
        let before = shown()
        var task = start()
        while let t = task {
            await t.value
            await settled()                     // a scan that landed during a note's file work was not shown: the one that settling asks for is
            if shown() != before { return }     // one that began after the request has been shown: this one, or a newer one that took its place
            task = current() == t ? start() : current()
        }
    }

    /// Returns when no operation on the way is about the note (a note being made has no file until then, and one being renamed is not yet where it is shown).
    func settled(_ id: String) async {
        while isBusy(id) { await settled() }
    }
}

/// A folder move that has been asked for and is being carried out: shown in its new place, or under its new name, at once (`pending` on the stores), until
/// the move is on disk and indexed.
nonisolated struct PendingFolderMove: Equatable {
    struct Placement: Equatable { let names: [String]; let index: Int }
    let folder: String
    let parent: String
    /// The name it will have: its own, or the new one of a rename.
    let name: String
    let placement: Placement?
    var newPath: String { FolderPath.join(parent, name) }
    /// A rename: the folder stays in its parent, under another name.
    var isRename: Bool { parent == FolderPath.parent(of: folder) }
}

nonisolated extension WorkspaceState {
    /// The folders as the sidebar lists them in the order the settings give them, with a move that is still being made already in its new place (the
    /// folder keeps the path it will have, so the sidebar does not redraw when the disk catches up), and a rename already under its new name (keeping its
    /// path until the disk has it, so its place, selection and openness stay as they are).
    func orderedFolders(of index: WorkspaceIndex, pending move: PendingFolderMove?) -> [FolderNode] {
        guard let move else { return ordered(index.folders) }
        if move.isRename { return ordered(index.folders.naming(move.folder, move.name)) }   // in its place, under its new name
        var shown = self
        shown.movedFolder(from: move.folder, to: move.newPath)
        if let place = move.placement { shown.placeFolder(move.name, in: move.parent, among: place.names, at: place.index) }
        return shown.ordered(index.folders.moving(move.folder, into: move.parent))
    }
}
