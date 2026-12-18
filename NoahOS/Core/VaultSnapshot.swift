import Foundation

/// A vault's notes as the last scan found them (their records and the picture each one's thumbnail shows, not their text), kept between launches so that a vault opens showing its
/// last state at once, with its folders, counts and notes, while a scan reads it again. Kept in the app's own caches, one file for each
/// vault, never in the vault: it is only a copy that can be lost, and a scan always has the last word. A file that cannot be read, or
/// is from another version, is as if there were none.
nonisolated enum VaultSnapshot {
    private struct File: Codable {
        var version: Int
        var notes: [NoteRecord]
        var thumbnails: [String: String]
    }

    private static let version = 2
    private static let queue = DispatchQueue(label: "VaultSnapshot", qos: .utility)

    static let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("VaultSnapshots")

    /// The index of the notes the vault had when it was last scanned, or nil if there is no snapshot of it.
    static func load(for root: URL, in directory: URL = defaultDirectory) -> VaultIndex? {
        guard let data = try? Data(contentsOf: file(for: root, in: directory)),
              let snapshot = try? JSONDecoder().decode(File.self, from: data), snapshot.version == version else { return nil }
        return VaultIndexer.listing(of: snapshot.notes, thumbnails: snapshot.thumbnails)
    }

    /// Keeps the vault's notes, and the picture each one's thumbnail shows, for the next launch, unless `shown` (what the lists have
    /// been showing, perhaps from the last snapshot) is the same. Written in the background, in the order asked; a failure only means
    /// there is no snapshot next time.
    static func save(_ index: VaultIndex, unlessSameAs shown: VaultIndex? = nil, for root: URL, in directory: URL = defaultDirectory) {
        queue.async {
            let notes = index.notes, thumbnails = index.thumbnails
            if let shown, shown.notes == notes, shown.thumbnails == thumbnails { return }
            let file = file(for: root, in: directory)
            guard let data = try? JSONEncoder().encode(File(version: version, notes: notes, thumbnails: thumbnails)) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Waits for what `save` has been asked to write.
    static func flush() { queue.sync {} }

    private static func file(for root: URL, in directory: URL) -> URL {
        directory.appendingPathComponent(DiskState.hash(Data(root.standardizedFileURL.path.utf8)) + ".json")
    }
}
