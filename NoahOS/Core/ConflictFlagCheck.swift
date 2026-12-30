import Foundation

/// When the notes' conflict flags are asked of iCloud, for both apps' stores. Asking is the one expensive thing a scan does (`WorkspaceIndexer.ConflictCheck`), so a scan asks only
/// about the notes that changed, and every note is asked about here, in the background, at most once in `interval`: what is found is given
/// to the store to put into its index when it is known.
@MainActor final class ConflictFlagCheck {
    /// How long the notes' flags are trusted: the notes that changed are asked about by the scans (a conflict is a change), and the rest again no sooner than this,
    /// as a safety net.
    static let interval: TimeInterval = 300

    private var task: Task<Void, Never>?
    private var checkedAt: Date?

    /// A workspace is opened: its first scan asks about every note, and the check that was running is for another workspace.
    func reset() {
        cancel()
        checkedAt = nil
    }

    func cancel() { task?.cancel() }

    /// Asks about every one of `notes`, unless that was done less than `interval` ago; `found` is given the flags, by note id. The caller checks that
    /// they are still for the workspace it shows.
    func runIfDue(root: URL, notes: [NoteRecord], found: @escaping @MainActor ([String: Bool]) -> Void) {
        if let last = checkedAt, Date().timeIntervalSince(last) < Self.interval { return }
        checkedAt = Date()
        task?.cancel()
        task = Task {
            let flags = await WorkspaceIndexer.conflictFlags(root: root, notes: notes)
            guard !Task.isCancelled else { return }
            found(flags)
        }
    }
}
