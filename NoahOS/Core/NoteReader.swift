import Foundation

/// Coordinated, read-only note loading. Coordinated reads also make iCloud download an evicted file.
nonisolated enum NoteReader {
    static func read(_ url: URL) -> Data? {
        var coordError: NSError?
        var out: Data?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            out = try? Data(contentsOf: u)
        }
        return coordError == nil ? out : nil
    }
}
