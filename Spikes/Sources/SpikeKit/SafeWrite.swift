import Foundation
import CryptoKit

/// What the editor believed was on disk when the note was loaded.
public struct FileSnapshot {
    public let data: Data
    public let sha256: String
    public let mtime: Date
    public static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    public init(data: Data, mtime: Date) {
        self.data = data
        self.sha256 = Self.hash(data)
        self.mtime = mtime
    }
}

public enum SaveError: Error, CustomStringConvertible {
    case conflict(onDisk: Data)
    case missing
    case verifyFailed
    public var description: String {
        switch self {
        case .conflict: return "conflict: file changed on disk since it was loaded"
        case .missing: return "file no longer exists"
        case .verifyFailed: return "read-back after write did not match"
        }
    }
}

public enum NoteIO {
    static func mtime(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Coordinated read. Never writes.
    public static func load(_ url: URL, presenter: NSFilePresenter? = nil) throws -> FileSnapshot {
        var coordErr: NSError?
        var result: Result<FileSnapshot, Error>!
        NSFileCoordinator(filePresenter: presenter).coordinate(readingItemAt: url, options: [], error: &coordErr) { u in
            result = Result { FileSnapshot(data: try Data(contentsOf: u), mtime: mtime(u)) }
        }
        if let coordErr { throw coordErr }
        return try result.get()
    }

    public enum Strategy { case replaceItem, dataAtomic, inPlace }

    /// Compare-then-write under file coordination. Refuses to overwrite content that differs from `base`
    /// (compared by hash, not mtime, so a bare `touch` or an identical re-sync is not a conflict).
    @discardableResult
    public static func save(_ new: Data, to url: URL, base: FileSnapshot,
                            strategy: Strategy = .replaceItem, presenter: NSFilePresenter? = nil) throws -> FileSnapshot {
        var coordErr: NSError?
        var result: Result<FileSnapshot, Error>!
        NSFileCoordinator(filePresenter: presenter).coordinate(writingItemAt: url, options: .forReplacing, error: &coordErr) { u in
            result = Result {
                guard FileManager.default.fileExists(atPath: u.path) else { throw SaveError.missing }
                let onDisk = try Data(contentsOf: u)
                if FileSnapshot.hash(onDisk) != base.sha256 && onDisk != new { throw SaveError.conflict(onDisk: onDisk) }
                switch strategy {
                case .replaceItem:
                    let fm = FileManager.default
                    let dir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
                    defer { try? fm.removeItem(at: dir) }
                    let tmp = dir.appendingPathComponent("tmp")
                    try new.write(to: tmp)
                    _ = try fm.replaceItemAt(u, withItemAt: tmp, backupItemName: nil, options: [])
                case .dataAtomic:
                    try new.write(to: u, options: .atomic)
                case .inPlace:
                    let h = try FileHandle(forWritingTo: u)
                    defer { try? h.close() }
                    try h.truncate(atOffset: 0); try h.write(contentsOf: new)
                }
                guard try Data(contentsOf: u) == new else { throw SaveError.verifyFailed }
                return FileSnapshot(data: new, mtime: mtime(u))
            }
        }
        if let coordErr { throw coordErr }
        return try result.get()
    }
}
