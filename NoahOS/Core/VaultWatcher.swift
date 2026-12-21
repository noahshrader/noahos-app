import Foundation

#if os(macOS)
import CoreServices

/// Reports what changed under the vault (`VaultChanges`), after a quiet period. Read-only (FSEvents).
/// The stream owns a retained `Box`, not the watcher, so a callback can never touch a deallocated object.
nonisolated final class VaultWatcher: @unchecked Sendable {
    private final class Box {
        let rootComponents: Int
        let handler: @Sendable (VaultChanges) -> Void
        init(rootComponents: Int, handler: @escaping @Sendable (VaultChanges) -> Void) { self.rootComponents = rootComponents; self.handler = handler }
    }

    /// The system says it cannot say what changed (or that the vault itself did): everything is to be looked at again.
    private static let lostTrack = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
        | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagEventIdsWrapped)

    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "VaultWatcher")

    /// Only changes the index would list reach `onChange` (`VaultIndexer.isListed`): the indexer ignores the rest too, and the settings file's.
    init(root: URL, latency: TimeInterval = 1.0, onChange: @escaping @Sendable (VaultChanges) -> Void) {
        let root = root.standardizedFileURL
        let box = Box(rootComponents: root.pathComponents.count, handler: onChange)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passRetained(box).toOpaque(), retain: nil,
            release: { info in if let info { Unmanaged<Box>.fromOpaque(info).release() } },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            let box = Unmanaged<Box>.fromOpaque(info!).takeUnretainedValue()
            let changed = unsafeBitCast(paths, to: NSArray.self) as! [String]
            var changes = VaultChanges()
            for (path, flag) in zip(changed.prefix(count), UnsafeBufferPointer(start: flags, count: count)) {
                if flag & VaultWatcher.lostTrack != 0 { changes.needsScan = true; continue }
                changes.add(components: Array(URL(fileURLWithPath: path).pathComponents.dropFirst(box.rootComponents)),
                            isFolder: flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile) == 0)
            }
            if !changes.isEmpty { box.handler(changes) }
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
