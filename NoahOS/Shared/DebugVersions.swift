#if DEBUG
import Foundation

/// Debug builds only. `-devOtherVersion <file>` makes the note that opens report that file's text as a version iCloud kept, as a
/// change made on two devices at once would leave: it is offered until it is dealt with, and then no more. For seeing and trying the
/// choice (with `-devVault` and `-devNote` on a disposable vault); real conflicts need two devices.
private final class LaunchVersion: NoteVersionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var version: ConflictingVersion?
    init(_ data: Data) { version = ConflictingVersion(data: data, modified: Date(), device: "Test Device") }
    func conflictingVersions(of url: URL) -> [ConflictingVersion] { lock.withLock { version.map { [$0] } ?? [] } }
    func resolve(_ resolved: ConflictingVersion, of url: URL) { lock.withLock { if version == resolved { version = nil } } }
}

extension NoteFileSession {
    func useLaunchVersions() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-devOtherVersion"), arguments.indices.contains(flag + 1),
              let data = try? Data(contentsOf: URL(fileURLWithPath: arguments[flag + 1])) else { return }
        versions = LaunchVersion(data)
    }
}
#endif
