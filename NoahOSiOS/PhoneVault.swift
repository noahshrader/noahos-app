import SwiftUI
import Observation

/// The vault folder the person picked, and what is in it. The folder is chosen once with the system picker and remembered as a
/// bookmark. The notes are re-listed when the app comes to the front and whenever iCloud reports a change.
@MainActor @Observable final class PhoneVault {
    private(set) var url: URL?
    private(set) var index = VaultIndex.empty
    /// The notes, newest edit first. Sorted once per scan, not on every redraw.
    private(set) var notes: [NoteRecord] = []
    private(set) var isScanning = false
    var errorMessage: String?

    @ObservationIgnored private var scopeStarted = false
    @ObservationIgnored private var watcher: VaultWatcher?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    private let bookmarkKey = "vaultBookmark"

    init() {
        if let path = Self.debugVaultPath { open(URL(fileURLWithPath: path), scopeStarted: false) } else { restore() }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rescan() }   // changes made by a writer that skips file coordination are not announced
        }
    }

    // MARK: Choosing the folder

    func choose(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error): errorMessage = error.localizedDescription
        case .success(let picked):
            let started = picked.startAccessingSecurityScopedResource()
            do {
                UserDefaults.standard.set(try VaultBookmark.make(for: picked), forKey: bookmarkKey)
                open(picked, scopeStarted: started)
            } catch {
                if started { picked.stopAccessingSecurityScopedResource() }
                errorMessage = "Could not remember the folder: \(error.localizedDescription)"
            }
        }
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        guard let (saved, stale) = try? VaultBookmark.resolve(data) else {
            errorMessage = "The saved vault folder can no longer be opened. Choose it again."
            return
        }
        let started = saved.startAccessingSecurityScopedResource()
        if stale, let fresh = try? VaultBookmark.make(for: saved) { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        open(saved, scopeStarted: started)
    }

    private func open(_ folder: URL, scopeStarted started: Bool) {
        stopWatching()
        url = folder
        scopeStarted = started
        index = .empty
        notes = []
        errorMessage = nil
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil else {
            errorMessage = "NoahOS cannot read that folder. It may have been moved or deleted, or iCloud Drive may be off. Choose it again."
            stopWatching()
            url = nil
            return
        }
        rescan()
        watcher = VaultWatcher(root: folder) { [weak self] in Task { @MainActor [weak self] in self?.rescan() } }
    }

    private func stopWatching() {
        watcher?.stop(); watcher = nil
        scanTask?.cancel()
        if scopeStarted { url?.stopAccessingSecurityScopedResource(); scopeStarted = false }
    }

    // MARK: Listing the notes

    /// Off-main re-scan; a newer one replaces the one in flight. Unchanged notes are not read again.
    func rescan() {
        guard let root = url else { return }
        scanTask?.cancel()
        isScanning = true
        let previous = index
        scanTask = Task {
            let result = await VaultIndexer.scan(root: root, previous: previous)
            guard !Task.isCancelled, url == root else { return }
            index = result
            notes = result.notes.sorted { $0.modified > $1.modified }
            isScanning = false
        }
    }

    /// `-devVault <folder>` (Debug builds): opens a folder without the picker, for the simulator.
    private static var debugVaultPath: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-devVault"), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
        #else
        return nil
        #endif
    }
}
