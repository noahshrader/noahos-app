import Foundation

/// Reports that something under a folder changed, after a quiet period, through file presentation: the way iOS hears about
/// changes iCloud delivers (there is no FSEvents there). It sees changes made with file coordination, which is what iCloud and
/// well-behaved apps use, but not a plain write by an app that skips coordination: callers rescan when the app comes to the front.
/// Compiled on every platform so its tests run with the rest of Core; the Mac app uses `VaultWatcher`'s FSEvents instead.
nonisolated final class FilePresenterWatcher: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let rootComponents: Int
    private let latency: TimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "FilePresenterWatcher")
    private let lock = NSLock()
    private var generation = 0      // each change starts a new quiet period; only the last one reports
    private var stopped = false

    /// Only changes the index would list reach `onChange` (`VaultIndexer.isListed`).
    init(root: URL, latency: TimeInterval = 1.0, onChange: @escaping @Sendable () -> Void) {
        let root = root.standardizedFileURL
        presentedItemURL = root
        rootComponents = root.pathComponents.count
        self.latency = latency
        self.onChange = onChange
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func stop() {
        lock.lock(); let wasRunning = !stopped; stopped = true; lock.unlock()
        if wasRunning { NSFileCoordinator.removeFilePresenter(self) }
    }
    deinit { stop() }

    private func changed(_ url: URL?) {
        if let url, !VaultIndexer.isListed(Array(url.standardizedFileURL.pathComponents.dropFirst(rootComponents))) { return }
        lock.lock()
        generation += 1
        let mine = generation, live = !stopped
        lock.unlock()
        guard live else { return }
        queue.asyncAfter(deadline: .now() + latency) { [weak self] in
            guard let self else { return }
            lock.lock(); let report = mine == generation && !stopped; lock.unlock()
            if report { onChange() }
        }
    }

    func presentedItemDidChange() { changed(nil) }
    func presentedSubitemDidChange(at url: URL) { changed(url) }
    func presentedSubitemDidAppear(at url: URL) { changed(url) }
    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) { changed(oldURL); changed(newURL) }
    func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping @Sendable (Error?) -> Void) {
        changed(url)
        completionHandler(nil)
    }
}
