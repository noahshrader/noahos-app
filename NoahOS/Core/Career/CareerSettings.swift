import Foundation

/// What a source is, read from its address: which reader the cloud uses (`cloud/src/career`). A collector is a site that gathers roles from many companies; a company's own job board is on one of
/// three services; any other address that is an RSS or Atom feed is read as it is. An address of none of these is not a source (yet: a site needs its own reader).
nonisolated enum CareerSourceKind: String, Sendable, CaseIterable {
    case greenhouse, lever, ashby
    case weWorkRemotely, jobicy, remoteOK, himalayas, dribbble
    case feed

    var label: String {
        switch self {
        case .greenhouse: "Greenhouse"
        case .lever: "Lever"
        case .ashby: "Ashby"
        case .weWorkRemotely: "We Work Remotely"
        case .jobicy: "Jobicy"
        case .remoteOK: "Remote OK"
        case .himalayas: "Himalayas"
        case .dribbble: "Dribbble"
        case .feed: "Feed"
        }
    }
}

/// A place roles are read from: a name as shown and an address (made canonical when it is added, so the same place is never listed twice). What is asked of it, and what is kept, comes from the
/// profile (titles, keywords, where, pay), never from the source: a source is only where to look.
nonisolated struct CareerSource: Codable, Equatable, Hashable, Identifiable, Sendable {
    var name: String
    var address: String

    var kind: CareerSourceKind { Self.classify(address)?.kind ?? .feed }
    var id: String { address.lowercased() }

    /// The source an address names: a company's job board on Greenhouse, Lever or Ashby (a board's page or its API's: `boards.greenhouse.io/stripe`, `jobs.lever.co/palantir`,
    /// `jobs.ashbyhq.com/linear`), a collector site (any page of it), or an RSS or Atom feed. Nil for any other address, with or without `https://`.
    static func parse(_ text: String) -> CareerSource? {
        guard let found = classify(text) else { return nil }
        return CareerSource(name: found.name, address: found.address)
    }

    init(name: String, address: String) {
        self.name = name
        self.address = address
    }

    /// Only what names a source is read (the address is made canonical again), so that a hand-edited or older file can never hold an address the cloud would refuse.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let text = try c.decode(String.self, forKey: .address)
        guard let found = Self.classify(text) else { throw DecodingError.dataCorruptedError(forKey: .address, in: c, debugDescription: "Not a source") }
        let given = ((try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil)?.trimmingCharacters(in: .whitespaces) ?? ""
        name = given.isEmpty ? found.name : given
        address = found.address
    }

    private enum CodingKeys: String, CodingKey { case name, address }

    static func classify(_ text: String) -> (kind: CareerSourceKind, address: String, name: String)? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), isPublicHost(host) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        func board(_ kind: CareerSourceKind, _ root: String, _ token: String?) -> (CareerSourceKind, String, String)? {
            guard let token, isBoardName(token) else { return nil }
            return (kind, "https://\(root)/\(token)", token.prefix(1).uppercased() + token.dropFirst())
        }
        func site(_ kind: CareerSourceKind, _ address: String) -> (CareerSourceKind, String, String) { (kind, address, kind.label) }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        switch bare {
        case "boards.greenhouse.io", "job-boards.greenhouse.io", "job-boards.eu.greenhouse.io": return board(.greenhouse, "boards.greenhouse.io", parts.first)
        case "boards-api.greenhouse.io": return board(.greenhouse, "boards.greenhouse.io", parts.count >= 3 && parts[0] == "v1" && parts[1] == "boards" ? parts[2] : nil)
        case "jobs.lever.co", "jobs.eu.lever.co": return board(.lever, "jobs.lever.co", parts.first)
        case "api.lever.co": return board(.lever, "jobs.lever.co", parts.count >= 3 && parts[0] == "v0" && parts[1] == "postings" ? parts[2] : nil)
        case "jobs.ashbyhq.com": return board(.ashby, "jobs.ashbyhq.com", parts.first)
        case "api.ashbyhq.com": return board(.ashby, "jobs.ashbyhq.com", parts.count >= 3 && parts[0] == "posting-api" && parts[1] == "job-board" ? parts[2] : nil)
        case "weworkremotely.com": return site(.weWorkRemotely, "https://weworkremotely.com")
        case "jobicy.com": return site(.jobicy, "https://jobicy.com")
        case "remoteok.com", "remoteok.io": return site(.remoteOK, "https://remoteok.com")
        case "himalayas.app": return site(.himalayas, "https://himalayas.app")
        case "dribbble.com": return parts.first == "jobs" ? site(.dribbble, "https://dribbble.com/jobs") : nil
        default:
            guard isFeedPath(parts) else { return nil }
            var feed = URLComponents(url: url, resolvingAgainstBaseURL: false) ?? URLComponents()
            feed.fragment = nil
            feed.host = host
            guard let address = feed.url?.absoluteString else { return nil }
            return (.feed, address, bare)
        }
    }

    /// A name in a job board: letters, digits and a few marks, as the cloud accepts them (it goes into a request to the board's API).
    static func isBoardName(_ text: String) -> Bool {
        func alphanumeric(_ s: Unicode.Scalar) -> Bool { ("A"..."Z").contains(s) || ("a"..."z").contains(s) || ("0"..."9").contains(s) }
        guard let first = text.unicodeScalars.first, text.unicodeScalars.count <= 100, alphanumeric(first) else { return false }
        return text.unicodeScalars.allSatisfy { alphanumeric($0) || "._-".unicodeScalars.contains($0) }
    }

    /// A name on the public internet: two or more labels of letters, digits and hyphens, not an address of numbers, so that the cloud is never sent to a machine of its own.
    static func isPublicHost(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, host.count <= 253, labels.last?.allSatisfy({ $0.isLetter }) == true else { return false }
        return labels.allSatisfy { !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" && $0.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" } }
    }

    private static func isFeedPath(_ parts: [String]) -> Bool {
        guard let last = parts.last?.lowercased() else { return false }
        return ["rss", "xml", "atom"].contains(where: { last.hasSuffix("." + $0) }) || last == "rss" || last == "feed" || last == "atom"
    }
}

/// Where a role may be worked from: remote and open to someone in the United States (the default), or remote from anywhere.
nonisolated enum CareerRegion: String, Codable, CaseIterable, Sendable {
    case usRemote, anyRemote

    var label: String { self == .usRemote ? "Remote, United States" : "Remote, anywhere" }
}

/// Career Discovery's switch and the profile it searches by, kept in the workspace's state file (so a change is the phone's too), off until the person turns it on. The Mac tells the cloud
/// (`CareerSync`), which does the searching; while the feature is off the cloud is told only that, and holds no profile. What the titles and keywords match is the cloud's (Phase 2).
nonisolated struct CareerSettings: Codable, Equatable, Sendable {
    /// Nothing runs, is sent to a model, or is stored until this is on.
    var enabled = false
    /// A few sentences on what the person wants: the only personal text the model is given.
    var lookingFor = CareerSettings.defaultLookingFor
    var includeTitles = CareerSettings.defaultIncludeTitles
    var excludeTitles = CareerSettings.defaultExcludeTitles
    var keywords: [String] = []
    /// Where roles are read from: the collector sites to begin with, and whatever the person adds (or asks Claude to add), a company's job board or another site, in one list.
    var sources = CareerSettings.defaultSources
    var blockedCompanies: [String] = []
    var region = CareerRegion.usRemote
    /// A yearly pay below which a role whose pay is published is left out; nil for none (a role with no published pay is never left out for it).
    var salaryFloor: Int?
    /// The most roles sent to the model in one run.
    var evaluationLimit = CareerSettings.defaultEvaluationLimit

    static let evaluationLimits = 1...100
    static let defaultEvaluationLimit = 30

    init() {}

    /// Lenient, as the rest of the state file is: a missing or odd key keeps its default, so one entry never resets the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? enabled
        lookingFor = (try? c.decodeIfPresent(String.self, forKey: .lookingFor)) ?? lookingFor
        includeTitles = (try? c.decodeIfPresent([String].self, forKey: .includeTitles)) ?? includeTitles
        excludeTitles = (try? c.decodeIfPresent([String].self, forKey: .excludeTitles)) ?? excludeTitles
        keywords = (try? c.decodeIfPresent([String].self, forKey: .keywords)) ?? keywords
        if let kept = try? c.decodeIfPresent([Kept<CareerSource>].self, forKey: .sources) {
            var seen = Set<String>()
            sources = kept.compactMap(\.value).filter { seen.insert($0.id).inserted }      // an entry that is no source is dropped, the others kept
        }
        blockedCompanies = (try? c.decodeIfPresent([String].self, forKey: .blockedCompanies)) ?? blockedCompanies
        region = (try? c.decodeIfPresent(CareerRegion.self, forKey: .region)) ?? region
        salaryFloor = (try? c.decodeIfPresent(Int.self, forKey: .salaryFloor)).flatMap { $0 > 0 ? $0 : nil }
        let limit = (try? c.decodeIfPresent(Int.self, forKey: .evaluationLimit)) ?? evaluationLimit
        evaluationLimit = min(max(limit, Self.evaluationLimits.lowerBound), Self.evaluationLimits.upperBound)
    }

    /// Adds the source a pasted address names, shown under `name` (the address's own if none is given). False, and nothing added, if the address names no source or it is already there.
    @discardableResult mutating func addSource(address: String, name: String = "") -> Bool {
        guard var source = CareerSource.parse(address), !sources.contains(where: { $0.id == source.id }) else { return false }
        let given = name.trimmingCharacters(in: .whitespaces)
        if !given.isEmpty { source.name = given }
        sources.append(source)
        return true
    }

    static let defaultSources = ["weworkremotely.com", "jobicy.com", "remoteok.com", "himalayas.app", "dribbble.com/jobs"].compactMap(CareerSource.parse)

    static let defaultLookingFor = """
        Remote product design roles, leading or hands-on: Staff, Principal or Lead Product Designer; Design Manager, Director or Head of Product Design; Founding Designer or the first design lead at a smaller company; \
        Design Engineer and similar roles where design and engineering overlap. I value product ownership, systems thinking, complex B2B or SaaS products, leadership alongside hands-on building, close work \
        with engineering, shaping an early product, and AI-enabled product development. Not interested in entry-level roles, purely visual or marketing design, or roles that are only on site.
        """

    static let defaultIncludeTitles = ["Product Designer", "Product Design Lead", "Product Design Manager", "Design Manager", "Head of Design", "Head of Product Design", "Director of Design", "Director of Product Design",
                                       "Founding Designer", "Design Engineer", "UX Designer", "UX/UI Designer"]
    static let defaultExcludeTitles = ["Intern", "Junior", "Associate", "Graphic Designer", "Brand Designer", "Visual Designer", "Marketing Designer", "Chip", "Hardware", "Mechanical", "Electrical",
                                        "RTL", "ASIC", "FPGA", "Silicon", "Verification", "Physical Design", "Analog", "Semiconductor"]
}

/// A value of a list that is read if it can be and skipped if it cannot, so that one odd entry never costs the others.
private nonisolated struct Kept<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
