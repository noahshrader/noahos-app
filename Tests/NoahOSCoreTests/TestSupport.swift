import Foundation
@testable import NoahOSCore

extension NoteRecord {
    /// A note at `path` in an index built by hand: its title and folder are the path's, and nothing else is known of it.
    static func stub(_ path: String) -> NoteRecord {
        NoteRecord(id: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, folder: (path as NSString).deletingLastPathComponent,
                   modified: .distantPast, created: .distantPast, byteCount: 0, tags: [], contentSkipped: false)
    }
}

/// A throwaway workspace in the temporary directory, removed when the value goes away.
final class ScratchWorkspace {
    let root: URL
    init() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("noahos-scratch-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult func write(_ path: String, _ text: String = "") -> URL {
        let url = root.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: url)
        return url
    }
    func read(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
}
