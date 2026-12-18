import Foundation

#if os(macOS)
import CoreServices

/// Reports that *something* under the vault changed, after a quiet period. Read-only (FSEvents).
/// The stream owns a retained `Box`, not the watcher, so a callback can never touch a deallocated object.
nonisolated final class VaultWatcher: @unchecked Sendable {
    private final class Box {
        let rootComponents: Int
        let handler: @Sendable () -> Void
        init(rootComponents: Int, handler: @escaping @Sendable () -> Void) { self.rootComponents = rootComponents; self.handler = handler }
    }

    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "VaultWatcher")

    /// Only changes the index would list reach `onChange` (`VaultIndexer.isListed`): the indexer ignores the rest too.
    init(root: URL, latency: TimeInterval = 1.0, onChange: @escaping @Sendable () -> Void) {
        let root = root.standardizedFileURL
        let box = Box(rootComponents: root.pathComponents.count, handler: onChange)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passRetained(box).toOpaque(), retain: nil,
            release: { info in if let info { Unmanaged<Box>.fromOpaque(info).release() } },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            let box = Unmanaged<Box>.fromOpaque(info!).takeUnretainedValue()
            let changed = unsafeBitCast(paths, to: NSArray.self) as! [String]
            let visible = changed.prefix(count).contains { path in
                VaultIndexer.isListed(Array(URL(fileURLWithPath: path).pathComponents.dropFirst(box.rootComponents)))
            }
            if visible { box.handler() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes))
        if let stream { FSEventStreamSetDispatchQueue(stream, queue); FSEventStreamStart(stream) }
        else { Unmanaged.passUnretained(box).release() }   // the stream never took ownership of the retained Box
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil
    }
    deinit { stop() }
}
#else
/// There is no FSEvents on iOS: changes arrive through file presentation instead.
typealias VaultWatcher = FilePresenterWatcher
#endif
