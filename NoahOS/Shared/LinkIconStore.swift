import Foundation
import ImageIO

/// The icons of the sites a note links to, for a link chip to draw: kept in memory and in the Caches folder (so a site is asked once, not once a launch, and the system may clear them), asked of
/// the site itself (`LinkIcons`) and only when a link to it is first drawn, so a note that is not read asks for nothing. A site that answered and has no icon is not asked again for a week; one
/// that could not be reached (offline) is not asked again until the next launch. Two sites are asked at a time. `didChange` is posted when an icon has arrived, so that the text is drawn again.
@MainActor final class LinkIconStore {
    static let shared = LinkIconStore()
    static let didChange = Notification.Name("noahos.linkIconsChanged")

    /// How long a site that gave no icon is left alone.
    private static let retryAfter: TimeInterval = 7 * 24 * 3600
    /// The most icons kept in the Caches folder; the oldest go first.
    private static let keptIcons = 500
    private static let maxConcurrentLookups = 2
    /// The size an icon is kept at, in pixels: a few times what it is drawn at.
    private static let pixels = 64

    private enum Entry { case icon(CGImage), none, asking }
    private var entries: [String: Entry] = [:]
    private var queue: [(site: String, link: URL)] = []
    private var active = 0
    private let directory: URL
    private let fetch: LinkIcons.Fetch
    private var trimmed = false

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LinkIcons", isDirectory: true),
         fetch: @escaping LinkIcons.Fetch = LinkIconStore.fetchFromNetwork) {
        self.directory = directory
        self.fetch = fetch
    }

    /// The icon of the site `link` is on, if it is known, and otherwise nil: its lookup is started (once), and `didChange` says when there is an icon. Nil too for a link that is not to a
    /// public web page, which has none.
    func icon(for link: URL) -> CGImage? {
        guard let site = LinkIcons.site(of: link) else { return nil }
        if entries[site] == nil {
            entries[site] = loadFromDisk(site)
            if entries[site] == nil { entries[site] = .asking; queue.append((site, link)); drain() }
        }
        if case .icon(let image)? = entries[site] { return image }
        return nil
    }

    // MARK: Looking up

    private func drain() {
        while active < Self.maxConcurrentLookups, !queue.isEmpty {
            let (site, link) = queue.removeFirst()
            active += 1
            Task {
                let outcome = await LinkIcons.find(forSiteOf: link, fetch: fetch)
                finish(site, outcome)
            }
        }
    }

    private func finish(_ site: String, _ outcome: LinkIcons.Outcome) {
        active -= 1
        defer { drain() }
        switch outcome {
        case .icon(let data):
            guard let image = Self.decode(data) else { fallthrough }      // bytes that look like a picture and are not one
            entries[site] = .icon(image)
            try? write(data, for: site, as: "icon")
            trimOnce()
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        case .absent:
            entries[site] = Entry.none
            try? write(Data(), for: site, as: "none")
        case .unreachable:
            entries[site] = Entry.none      // for this launch only: nothing is kept
        }
    }

    // MARK: Kept

    private func file(_ site: String, _ kind: String) -> URL { directory.appendingPathComponent("\(site).\(kind)") }

    private func loadFromDisk(_ site: String) -> Entry? {
        if let data = try? Data(contentsOf: file(site, "icon")), let image = Self.decode(data) { return .icon(image) }
        let none = file(site, "none")
        if let modified = (try? none.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            if Date().timeIntervalSince(modified) < Self.retryAfter { return Entry.none }
            try? FileManager.default.removeItem(at: none)      // a week has gone: ask again
        }
        return nil
    }

    private func write(_ data: Data, for site: String, as kind: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file(site, kind), options: .atomic)
        try? FileManager.default.removeItem(at: file(site, kind == "icon" ? "none" : "icon"))
    }

    /// Keeps the folder to `keptIcons` files, once a launch, when an icon is first written.
    private func trimOnce() {
        guard !trimmed else { return }
        trimmed = true
        let directory = directory
        Task.detached(priority: .utility) {
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys), files.count > Self.keptIcons else { return }
            let oldestFirst = files.sorted {
                ((try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast) < ((try? $1.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast)
            }
            for file in oldestFirst.prefix(files.count - Self.keptIcons) { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// The picture a favicon's bytes are, at most `pixels` along its longer side; nil if the system cannot read them. An `.ico` is read at its largest size.
    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: The network

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral      // no cookies, kept or sent
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    private static let userAgent = "Mozilla/5.0 (compatible; NoahOS/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"); link icons)"

    /// Reads at most `maxBytes` of what is at `url` (and stops after `stopAfter`, when it has been read); nil if the site did not answer with success, and throws if there was no answer.
    nonisolated static func fetchFromNetwork(_ url: URL, accept: String, maxBytes: Int, stopAfter: String?) async throws -> Data? {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return nil }
        var data = Data()
        let marker = stopAfter.map { Array($0.lowercased().utf8) }
        func lowercased(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte + 32 : byte }
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= maxBytes { break }
                if let marker, lowercased(byte) == marker.last, data.suffix(marker.count).map(lowercased) == marker { break }
            }
        } catch { if data.isEmpty { throw error }; return data }      // what was read before the connection broke is still what the site sent
        return data
    }
}
