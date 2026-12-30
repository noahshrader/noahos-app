import Foundation

/// A version of a note that iCloud kept when two devices changed it at once: the file itself is the one iCloud chose, and this is
/// another. Never found by a file's name (a workspace is full of notes called "… 2.md"): only iCloud's own record of a conflict counts.
nonisolated struct ConflictingVersion: Equatable, Sendable {
    let data: Data
    let modified: Date?
    let device: String?
}

/// Where a note's conflicting versions are kept, so that a session's handling of them can be tested without iCloud.
nonisolated protocol NoteVersionStore: Sendable {
    /// The versions of the note that are still waiting for a choice, oldest first, whose bytes are on this device.
    func conflictingVersions(of url: URL) -> [ConflictingVersion]
    /// The person has dealt with this version: it is no longer reported, and once none is left waiting, the versions iCloud kept for
    /// the conflict are removed (left in place they would sync to every device and count against the person's storage).
    func resolve(_ version: ConflictingVersion, of url: URL)
}

/// `NSFileVersion`: how a conflict between devices is reported for a file iCloud Drive syncs (Apple's TN2336).
nonisolated struct ICloudVersions: NoteVersionStore {
    func conflictingVersions(of url: URL) -> [ConflictingVersion] {
        (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [])
            .sorted { ($0.modificationDate ?? .distantPast) < ($1.modificationDate ?? .distantPast) }
            .compactMap { version in
                guard version.hasLocalContents, let (data, _) = NoteWriter.read(version.url) else { return nil }
                return ConflictingVersion(data: data, modified: version.modificationDate, device: version.localizedNameOfSavingComputer)
            }
    }

    func resolve(_ version: ConflictingVersion, of url: URL) {
        let matching = (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).filter { NoteWriter.read($0.url)?.data == version.data }
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [], error: &error) { url in
            for waiting in matching { waiting.isResolved = true }
            if (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).isEmpty { try? NSFileVersion.removeOtherVersionsOfItem(at: url) }
        }
    }
}
