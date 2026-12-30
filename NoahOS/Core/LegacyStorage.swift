import Foundation

/// What the app stored under the name it first had for the folder it opens, moved to the names it has now, once: the saved choice of the folder (so that one chosen before the
/// rename is still open, and the person is not asked for it again) and the folder of the last scans (so that the first launch still shows the notes at once). Asked for at every
/// launch and doing nothing once the names are the new ones; a name that is already there is never written over. The only place the old name is written.
nonisolated enum LegacyStorage {
    /// The keys of the saved choice of the folder: the old one, and the one it is kept under now.
    private static let bookmarkKeys = [("vaultBookmark", "workspaceBookmark"), ("vaultBookmark.readWrite", "workspaceBookmark.readWrite")]

    static func migrate(defaults: UserDefaults = .standard, caches: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]) {
        for (old, new) in bookmarkKeys {
            guard defaults.object(forKey: new) == nil, let saved = defaults.object(forKey: old) else { continue }
            defaults.set(saved, forKey: new)
            defaults.removeObject(forKey: old)
        }
        let old = caches.appendingPathComponent("VaultSnapshots"), new = caches.appendingPathComponent(WorkspaceSnapshot.directoryName)
        if FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: new.path) {
            try? FileManager.default.moveItem(at: old, to: new)
        }
    }
}
