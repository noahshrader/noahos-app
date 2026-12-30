import Foundation
import CryptoKit

/// Identity of a file's contents: what the editor believes is on disk. Compared by hash, never by date.
nonisolated struct DiskState: Equatable, Sendable {
    let sha256: String

    static func hash(_ data: Data) -> String {
        var hex = [UInt8]()
        hex.reserveCapacity(SHA256.byteCount * 2)
        for byte in SHA256.hash(data: data) { hex.append(digits[Int(byte >> 4)]); hex.append(digits[Int(byte & 15)]) }
        return String(decoding: hex, as: UTF8.self)
    }
    private static let digits = Array("0123456789abcdef".utf8)
    init(data: Data) { sha256 = Self.hash(data) }
}

/// What a file looks like from outside without reading it: its modification date and size, which is what the workspace's index holds of a note
/// (`NoteRecord.stamp`). Equal stamps are not proof that two files are the same (`DiskState` is); they say the index has nothing new to tell.
nonisolated struct FileStamp: Equatable, Sendable {
    let modified: Date
    let byteCount: Int

    init(modified: Date, byteCount: Int) { self.modified = modified; self.byteCount = byteCount }

    init?(of url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate, let size = values.fileSize else { return nil }
        self.init(modified: modified, byteCount: size)
    }
}

nonisolated extension NoteRecord {
    var stamp: FileStamp { FileStamp(modified: modified, byteCount: byteCount) }
}

nonisolated enum SaveOutcome: Equatable, Sendable {
    case saved(DiskState)       // bytes were replaced
    case unchanged(DiskState)   // disk already held exactly these bytes: nothing was written
}

nonisolated enum SaveError: Error, Equatable, Sendable {
    case conflict(onDisk: Data)   // the file changed since it was loaded: nothing was written
    case missing                  // the file is gone: nothing was written
    case verifyFailed             // the staged copy did not read back identically: the note was not touched
}

/// All note writes in the app go through here. A save never overwrites bytes the editor has not seen:
/// it is refused unless the file on disk still matches what was loaded (by hash, not date).
nonisolated enum NoteWriter {
    /// Changes the text of a note in its file, for a note that is not open: `change` is given the text and returns what it is to become, or
    /// nil to leave it. A note that cannot be edited is left alone, and so is one that changed since it was read (it is saved only if the
    /// file still holds what was read).
    static func rewrite(fileAt url: URL, _ change: (String) -> String?) throws {
        guard let (data, state) = read(url) else { throw OperationError.notFound(NotePath.title(of: url)) }
        guard case .editable(let text) = NoteContent.decode(data) else { throw OperationError.failed("It can’t be edited here, so it was left as it was.") }
        guard let changed = change(text) else { return }
        do { _ = try save(Data(changed.utf8), to: url, expecting: state.sha256) }
        catch SaveError.conflict { throw OperationError.failed("The note changed meanwhile, so it was left as it was.") }
        catch SaveError.missing { throw OperationError.notFound(NotePath.title(of: url)) }
        catch SaveError.verifyFailed { throw OperationError.failed("The note could not be saved safely, so it was left as it was.") }
    }

    /// Coordinated read. Also makes iCloud download an evicted file.
    static func read(_ url: URL) -> (data: Data, state: DiskState)? {
        var coordError: NSError?
        var result: (Data, DiskState)?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            if let data = try? Data(contentsOf: u) { result = (data, DiskState(data: data)) }
        }
        return coordError == nil ? result : nil
    }

    /// Replaces the note with `new` if (and only if) the file still hashes to `expecting`.
    /// Order matters: stage and verify the new bytes in a temporary file first, re-check the original, then swap atomically,
    /// so a failure at any step leaves the note exactly as it was. The swap keeps permissions and extended attributes.
    /// A writer that does not use file coordination can still slip in between the final check and the swap; that window is
    /// as small as it can be made, and the next save will report that edit as a conflict.
    static func save(_ new: Data, to url: URL, expecting expected: String) throws -> SaveOutcome {
        var coordError: NSError?
        var result: Result<SaveOutcome, Error>!
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            result = Result {
                let fm = FileManager.default
                guard fm.fileExists(atPath: u.path) else { throw SaveError.missing }
                let onDisk = try Data(contentsOf: u)
                if onDisk == new { return .unchanged(DiskState(data: onDisk)) }
                if DiskState.hash(onDisk) != expected { throw SaveError.conflict(onDisk: onDisk) }

                let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
                defer { try? fm.removeItem(at: staging) }
                let staged = staging.appendingPathComponent("note")
                try new.write(to: staged)
                guard try Data(contentsOf: staged) == new else { throw SaveError.verifyFailed }

                let again = try Data(contentsOf: u)                     // last look before the swap
                if DiskState.hash(again) != expected { throw SaveError.conflict(onDisk: again) }
                _ = try fm.replaceItemAt(u, withItemAt: staged, backupItemName: nil, options: [])
                return .saved(DiskState(data: new))
            }
        }
        if let coordError { throw coordError }
        return try result.get()
    }

    /// Writes `data` as a new note next to `url` ("Name (my edits).md", then "(my edits 2)", ...; `label` is what is in the brackets).
    /// Never overwrites anything.
    static func saveCopy(_ data: Data, besideNoteAt url: URL, label: String = "my edits") throws -> URL {
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        for n in 1...50 {
            let name = n == 1 ? "\(stem) (\(label)).md" : "\(stem) (\(label) \(n)).md"
            let candidate = dir.appendingPathComponent(name)
            do { try data.write(to: candidate, options: .withoutOverwriting); return candidate }
            catch let e as CocoaError where e.code == .fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
