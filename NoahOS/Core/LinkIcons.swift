import Foundation

/// How a link chip gets its site's icon: which sites are asked, where the icon is looked for in a page, and what is accepted as one. Nothing here touches the network or
/// the UI: what is fetched is given to `LinkIcons.find`, so a site's page and icon can be invented in a test. The icon is asked of the site itself, so no third party is told
/// what a note links to.
nonisolated enum LinkIcons {
    /// The most of an icon that is read; multi-size `.ico` files commonly run 30 to 60 KB.
    static let maxIconBytes = 64 * 1024
    /// The most of a page that is read: its head, where the icon is named, comes first.
    static let maxPageBytes = 256 * 1024
    /// The most addresses tried for a site: the page's own, best first, then `/favicon.ico`.
    static let maxCandidates = 4
    /// The point size an icon is meant for, at which a candidate with no size of its own is taken to be.
    private static let wantedSide = 32

    /// What a link's site is called for its icon: its host, lower case and without `www.`. Nil for a link that is not a web page, and for a host that is not a public site
    /// (an address, a name on the local network): such a link is never asked for an icon.
    static func site(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", var host = url.host(percentEncoded: false)?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard isPublic(host) else { return nil }
        return host
    }

    private static let localSuffixes = [".local", ".localhost", ".internal", ".lan", ".home", ".home.arpa", ".corp", ".intranet"]

    private static func isPublic(_ host: String) -> Bool {
        guard host.contains("."), host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              !localSuffixes.contains(where: host.hasSuffix) else { return false }
        return !(host.split(separator: ".").allSatisfy { $0.allSatisfy(\.isNumber) })      // not an IPv4 address
    }

    // MARK: Where a page names its icons

    /// The addresses to try for an icon, best first, from the page at `page`: its `<link rel="icon">`s nearest the size wanted, then an Apple touch icon, then `/favicon.ico`.
    static func candidates(inPage html: String, at page: URL) -> [URL] {
        var icons: [(url: URL, distance: Int)] = [], touch: [URL] = []
        for tag in linkTags(inHeadOf: html) {
            guard let rel = attribute("rel", in: tag)?.lowercased().split(whereSeparator: \.isWhitespace), let href = attribute("href", in: tag),
                  let url = URL(string: href, relativeTo: page)?.absoluteURL, url.scheme == "http" || url.scheme == "https" else { continue }
            if attribute("type", in: tag)?.lowercased().contains("svg") == true || url.pathExtension.lowercased() == "svg" { continue }      // not drawn the same on every platform
            if rel.contains("apple-touch-icon") { touch.append(url) }
            else if rel.contains("icon") { icons.append((url, distance(ofSizes: attribute("sizes", in: tag)))) }
        }
        var found = icons.enumerated().sorted { ($0.element.distance, $0.offset) < ($1.element.distance, $1.offset) }.map(\.element.url) + touch
        if let root = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL { found.append(root) }
        var seen = Set<URL>()
        return Array(found.filter { seen.insert($0).inserted }.prefix(maxCandidates))
    }

    /// How far the largest of the sizes a `sizes` attribute lists (`16x16 32x32`, or `any`) is from the size wanted.
    private static func distance(ofSizes sizes: String?) -> Int {
        let sides = (sizes ?? "").lowercased().split(whereSeparator: \.isWhitespace).compactMap { $0.split(separator: "x").first.flatMap { Int($0) } }
        return abs((sides.max() ?? 16) - wantedSide)      // an icon that does not say is a favicon's usual 16
    }

    private static let linkTag = try! NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive)

    private static func linkTags(inHeadOf html: String) -> [String] {
        let head = html.range(of: "<body", options: .caseInsensitive).map { String(html[..<$0.lowerBound]) } ?? html
        let ns = head as NSString
        return linkTag.matches(in: head, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// The value of each attribute read from a `<link>`, quoted or not.
    private static let attributes: [String: NSRegularExpression] = Dictionary(uniqueKeysWithValues: ["rel", "href", "type", "sizes"].map { name in
        (name, try! NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))", options: .caseInsensitive))
    })

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let pattern = attributes[name],
              let match = pattern.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) else { return nil }
        for group in 1...3 where match.range(at: group).location != NSNotFound {
            return GranolaText.decodeEntities((tag as NSString).substring(with: match.range(at: group)))
        }
        return nil
    }

    // MARK: What is accepted as an icon

    /// Whether `data` is a picture an icon can be: not empty, not over `maxIconBytes`, and one of the formats a favicon comes in, by its first bytes (a server's word for what it
    /// sends, or an error page it sent with a good status, is not trusted).
    static func isIcon(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maxIconBytes else { return false }
        let b = [UInt8](data.prefix(12))
        func starts(_ signature: [UInt8]) -> Bool { b.count >= signature.count && Array(b.prefix(signature.count)) == signature }
        return starts([0x89, 0x50, 0x4E, 0x47]) || starts([0x00, 0x00, 0x01, 0x00]) || starts([0x47, 0x49, 0x46, 0x38]) || starts([0xFF, 0xD8, 0xFF])
            || (starts([0x52, 0x49, 0x46, 0x46]) && b.count >= 12 && Array(b[8..<12]) == Array("WEBP".utf8))
    }

    /// What is read from an address: `maxBytes` at most, and, for a page, up to the end of its head (`stopAfter`). Nil where the site answered without success (not found, refused);
    /// it throws where there was no answer (no connection, a timeout), which says nothing about the site.
    typealias Fetch = @Sendable (_ url: URL, _ accept: String, _ maxBytes: Int, _ stopAfter: String?) async throws -> Data?

    enum Outcome: Equatable, Sendable {
        case icon(Data)
        /// The site answered and has no icon: it is not asked again for a while.
        case absent
        /// There was no answer to some of what was asked and no icon was found: it says nothing about the site, so it is asked again another time.
        case unreachable
    }

    /// The icon of the site `link` is on, as the bytes of a picture: the page at the site's root names it, `/favicon.ico` is tried where it does not, and a page that refuses the request
    /// (a sign-in wall) still has that. The site's root, over https (the system does not allow plain http), not the link's own page, so that every link to a site is one lookup.
    static func find(forSiteOf link: URL, fetch: Fetch) async -> Outcome {
        guard site(of: link) != nil, var parts = URLComponents(url: link, resolvingAgainstBaseURL: false) else { return .absent }
        parts.scheme = "https"; parts.port = nil; parts.path = "/"; parts.query = nil; parts.fragment = nil; parts.user = nil; parts.password = nil
        guard let root = parts.url else { return .absent }
        var unanswered = false
        var html = ""
        do { html = try await fetch(root, "text/html,application/xhtml+xml", maxPageBytes, "</head>").map { String(decoding: $0, as: UTF8.self) } ?? "" } catch { unanswered = true }
        for candidate in candidates(inPage: html, at: root) {
            do { if let data = try await fetch(candidate, "image/*", maxIconBytes + 1, nil), isIcon(data) { return .icon(data) } } catch { unanswered = true }
        }
        return unanswered ? .unreachable : .absent
    }
}
