import Foundation

/// Whether a file is on this device, and the means to fetch it from iCloud. Nothing here is ever downloaded as a side effect of
/// looking: listing a workspace must not pull thousands of notes (see `WorkspaceIndexer`), so a download is always asked for by name.
nonisolated enum ICloudFile {
    enum Availability: Equatable, Sendable {
        case local             // the bytes are on this device
        case notDownloaded     // listed, but the bytes are still in iCloud
        case downloading       // iCloud is fetching them now
    }

    enum DownloadError: LocalizedError, Equatable, Sendable {
        case timedOut

        var errorDescription: String? { "iCloud has not delivered this note yet. Check the connection and open it again." }
    }

    /// iCloud may list a file that is not on the device as a hidden stub next to where it belongs: "Note.md" becomes ".Note.md.icloud".
    static func stubName(for name: String) -> String { "." + name + ".icloud" }

    /// "Note.md" for ".Note.md.icloud"; nil when `name` is not a stub's.
    static func realName(ofStub name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > ".icloud".count + 1 else { return nil }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    /// Whether the item (a workspace's folder) is kept in iCloud. Only there can a note have conflicting versions from another device.
    static func isInICloud(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
    }

    /// A file whose bytes are not on this device although it is listed under its own name (APFS "dataless"): reading it would download it.
    static func isDataless(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return st.st_flags & datalessFlag != 0
    }
    private static let datalessFlag: UInt32 = 0x4000_0000 // SF_DATALESS

    /// The state of the file at `url`, which is named as the note is (never as its stub); nil when neither it nor a stub exists.
    static func availability(of url: URL) -> Availability? {
        let stub = url.deletingLastPathComponent().appendingPathComponent(stubName(for: url.lastPathComponent))
        let present: URL
        if FileManager.default.fileExists(atPath: url.path) {
            if !isDataless(url) { return .local }
            present = url
        } else if FileManager.default.fileExists(atPath: stub.path) {
            present = stub
        } else { return nil }
        let values = try? present.resourceValues(forKeys: [.ubiquitousItemIsDownloadingKey])
        return values?.ubiquitousItemIsDownloading == true ? .downloading : .notDownloaded
    }

    /// Asks iCloud to fetch the file and returns once it is on the device. Checks twice a second because iCloud outside the app's
    /// own container offers no reliable change notification for one file. Cancelling the task stops waiting; the download goes on.
    static func download(_ url: URL, timeout: TimeInterval = 120) async throws {
        guard let state = availability(of: url) else { throw CocoaError(.fileNoSuchFile) }
        if state == .local { return }
        if state == .notDownloaded { try FileManager.default.startDownloadingUbiquitousItem(at: url) }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            guard let now = availability(of: url) else { throw CocoaError(.fileNoSuchFile) }   // deleted meanwhile
            if now == .local { return }
            try Task.checkCancellation()
            if Date() > deadline { throw DownloadError.timedOut }
            try await Task.sleep(for: .milliseconds(500))
        }
    }
}
