// Phase 0D spike: can a separate iOS app get persistent access to the Obsidian iCloud vault?
// Run on a PHYSICAL iPhone/iPad (the simulator has no access to the real iCloud container).
// Setup: Xcode > New > iOS App (SwiftUI), delete its ContentView/App files, add this file. No entitlements needed.
// READ-ONLY by default. The write test only creates/removes one scratch file and is off unless toggled; use it
// on a COPY of the vault, never the real one.
import SwiftUI
import UniformTypeIdentifiers

@main struct VaultAccessSpikeApp: App { var body: some Scene { WindowGroup { SpikeView() } } }

final class Presenter: NSObject, NSFilePresenter {
    let url: URL; let log: (String) -> Void
    let presentedItemOperationQueue = OperationQueue()
    var presentedItemURL: URL? { url }
    init(_ u: URL, _ l: @escaping (String) -> Void) { url = u; log = l }
    func presentedSubitemDidChange(at u: URL) { log("presenter: subitem changed \(u.lastPathComponent)") }
    func presentedSubitemDidAppear(at u: URL) { log("presenter: subitem appeared \(u.lastPathComponent)") }
}

@MainActor final class Model: ObservableObject {
    @Published var lines: [String] = []
    @Published var picking = false
    @Published var writeTest = false
    var presenter: Presenter?
    private var scoped: URL?   // access must outlive run(): the presenter keeps watching after it returns
    let key = "vaultBookmark"
    func log(_ s: String) { lines.append(s) }

    private func begin(_ url: URL) -> Bool {
        scoped?.stopAccessingSecurityScopedResource(); scoped = nil
        guard url.startAccessingSecurityScopedResource() else { return false }
        scoped = url
        return true
    }

    func picked(_ url: URL) {
        guard begin(url) else { log("startAccessing FAILED on picked URL"); return }
        do { UserDefaults.standard.set(try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil), forKey: key)
             log("bookmark saved") } catch { log("bookmark error: \(error)") }
        run(url)
    }

    func resume() {
        guard let data = UserDefaults.standard.data(forKey: key) else { log("no saved bookmark"); return }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            log("bookmark resolved, stale=\(stale)")
            guard begin(url) else { log("startAccessing FAILED after relaunch"); return }
            run(url)
        } catch { log("resolve error: \(error)") }
    }

    func run(_ root: URL) {
        let t0 = Date()
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey, .fileSizeKey]
        var md = 0, placeholders = 0, notDownloaded = 0, bytes = 0, firstMD: URL?
        if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) {
            for case let u as URL in e {
                let name = u.lastPathComponent
                if name.hasSuffix(".icloud") { placeholders += 1; continue }
                if name.hasPrefix(".") { e.skipDescendants(); continue }   // .obsidian, .trash, ...
                guard u.pathExtension == "md" else { continue }
                md += 1; if firstMD == nil { firstMD = u }
                let rv = try? u.resourceValues(forKeys: Set(keys))
                if let st = rv?.ubiquitousItemDownloadingStatus, st != .current { notDownloaded += 1 }
                bytes += rv?.fileSize ?? 0
            }
        }
        log(String(format: "enumerated %d .md (%.1f MB), %d .icloud placeholders, %d not-current, in %.2fs", md, Double(bytes)/1e6, placeholders, notDownloaded, Date().timeIntervalSince(t0)))
        // coordinated read of 25 notes (this also pulls evicted files down)
        var ok = 0, failed = 0
        let t1 = Date()
        if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let u as URL in e where !u.lastPathComponent.hasPrefix(".") && u.pathExtension == "md" && ok + failed < 25 {
                var err: NSError?
                NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { c in
                    if (try? Data(contentsOf: c)) != nil { ok += 1 } else { failed += 1 }
                }
                if err != nil { failed += 1 }
            }
        }
        log(String(format: "coordinated read: %d ok, %d failed in %.2fs", ok, failed, Date().timeIntervalSince(t1)))
        // change observation (cross-device/Mac edits while this app is foregrounded)
        if let old = presenter { NSFileCoordinator.removeFilePresenter(old) }
        presenter = Presenter(root) { [weak self] s in Task { @MainActor in self?.log(s) } }
        NSFileCoordinator.addFilePresenter(presenter!)
        log("watching with NSFilePresenter: edit a note on the Mac now and watch for events")
        if writeTest { scratchWrite(root) }
    }

    func scratchWrite(_ root: URL) {
        let f = root.appendingPathComponent("_phase0-ios-write-test.md")
        var err: NSError?
        NSFileCoordinator().coordinate(writingItemAt: f, options: .forReplacing, error: &err) { u in
            do { try Data("phase0 write test\n".utf8).write(to: u, options: .atomic); log("wrote scratch file (delete it by hand after checking the Mac sees it)") }
            catch { log("write error: \(error)") }
        }
        if let err { log("coordination error: \(err)") }
    }
}

struct SpikeView: View {
    @StateObject var m = Model()
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Pick vault folder") { m.picking = true }
                    Button("Resume from saved bookmark") { m.resume() }
                    Toggle("Write test (copy of vault only)", isOn: $m.writeTest)
                }
                Section("Log") { ForEach(Array(m.lines.enumerated()), id: \.offset) { Text($1).font(.footnote.monospaced()) } }
            }
            .navigationTitle("Vault access spike")
            .fileImporter(isPresented: $m.picking, allowedContentTypes: [.folder]) { r in
                if case .success(let u) = r { m.picked(u) } else { m.log("picker cancelled or failed") }
            }
            .onAppear { m.resume() }
        }
    }
}
