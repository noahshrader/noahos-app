import Foundation

/// The saved form of a chosen workspace folder, so the app can open it again after a relaunch without asking. The two platforms differ
/// only in how access is remembered: macOS needs a security-scoped bookmark, while on iOS the picked URL already carries its scope.
nonisolated enum WorkspaceBookmark {
    static func make(for url: URL) throws -> Data {
        #if os(macOS)
        try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    /// The folder a bookmark points to. `isStale` says it still resolved but should be saved again with `make(for:)`.
    static func resolve(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var stale = false
        #if os(macOS)
        let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        #endif
        return (url, stale)
    }
}
