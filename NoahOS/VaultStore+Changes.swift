import Foundation

/// Keeping the lists up to date with the disk without scanning the whole vault each time something is written. What the watcher reports
/// (`VaultChanges`) is looked at no more than it says: a note's file is read alone and patched into the index (`VaultIndex.reconciling`), the
/// settings file is read again, and only a change to anything else (a folder, an attachment, an iCloud stub, a great many notes at once) scans.
/// This app's own save of a note is taken up the same way the moment it is written, so that the report of it that follows finds nothing new.
extension VaultStore {
    /// What the watcher saw, after a quiet period.
    func vaultChanged(_ changes: VaultChanges) {
        if changes.settings { settings.refresh() }
        if changes.readsNotesAlone { reconcile(changes.notes) }
        else if changes.needsScan || !changes.notes.isEmpty { reload() }
    }

    /// Reads the files of these notes alone, in the order asked, and shows what differs from the index. Held back while a note or a folder is being
    /// changed (the disk is half way there): the scan that follows it takes it up.
    func reconcile(_ ids: Set<String>) {
        guard let root = vaultURL else { return }
        if pendingFolderMove != nil || isOperating { reloadsWhenSettled = true; return }
        let before = lastReconcile
        lastReconcile = Task {
            await before?.value
            let known = ids.reduce(into: [String: NoteRecord]()) { $0[$1] = index.notesByID[$1] }
            let readings = await Task.detached(priority: .userInitiated) {
                ids.reduce(into: [String: VaultIndexer.NoteReading]()) { $0[$1] = VaultIndexer.readNote($1, root: root, known: known[$1]) }
            }.value
            guard vaultURL == root else { return }
            guard pendingFolderMove == nil, !isOperating else { reloadsWhenSettled = true; return }
            guard let patched = index.reconciling(readings) else { return }
            let shown = index
            show(patched: patched)
            if remembersPlace { snapshots.keep(patched, unlessSameAs: shown, for: root) }
            if isSearching { searchChanged() }
        }
    }
}
