import Foundation

// The roles Career Discovery found, as the apps read them (`cloud/src/career/roles.ts`). Save and Dismiss are personal organisation inside NoahOS only: kept on the role in the cloud so the Mac and
// the phone agree, and never sent to any outside site.

/// What a list of roles shows: what has not been seen, everything still listed and not acted on, what was saved, what was dismissed.
nonisolated enum CareerFilter: String, CaseIterable, Identifiable, Sendable {
    case new, open, saved, dismissed
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// The cloud's times (ISO 8601, with or without fractions of a second).
nonisolated enum CareerDate {
    private static let plain = ISO8601DateFormatter()
    private static let fractional: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static func parse(_ iso: String) -> Date? { plain.date(from: iso) ?? fractional.date(from: iso) }
}

nonisolated enum CareerUserState: String, Codable, Sendable { case open, saved, dismissed }

nonisolated enum CareerPriority: String, Codable, Comparable, Sendable {
    case high = "High", medium = "Medium", low = "Low"
    private var rank: Int { switch self { case .high: 0; case .medium: 1; case .low: 2 } }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

nonisolated enum CareerEligibility: String, Codable, Sendable {
    case eligible, unclear, excluded
    /// How a card says it: unclear is said plainly.
    var title: String { switch self { case .eligible: "Eligible"; case .unclear: "Eligibility unclear"; case .excluded: "Not eligible" } }
}

nonisolated struct CareerRole: Codable, Equatable, Identifiable, Sendable {
    var id: String
    /// "job", or (later) "signal".
    var type: String
    var company: String
    var title: String
    /// The original posting: what "View job" opens.
    var url: String
    var applyUrl: String?
    var location: String
    var eligibility: CareerEligibility
    var salaryText: String?
    var postedAt: String?
    var firstSeenAt: String
    var priority: CareerPriority?
    /// The model's reading; nil until it has read the role (its priority is then the rules').
    var fitSummary: String?
    var caveats: String?
    /// False once the role is no longer on its board: a saved one stays, marked so.
    var listed: Bool
    var seen: Bool
    var userState: CareerUserState

    init(id: String, type: String = "job", company: String, title: String, url: String, applyUrl: String? = nil, location: String = "", eligibility: CareerEligibility = .unclear, salaryText: String? = nil,
         postedAt: String? = nil, firstSeenAt: String, priority: CareerPriority? = nil, fitSummary: String? = nil, caveats: String? = nil, listed: Bool = true, seen: Bool = false, userState: CareerUserState = .open) {
        self.id = id; self.type = type; self.company = company; self.title = title; self.url = url; self.applyUrl = applyUrl; self.location = location; self.eligibility = eligibility
        self.salaryText = salaryText; self.postedAt = postedAt; self.firstSeenAt = firstSeenAt; self.priority = priority; self.fitSummary = fitSummary; self.caveats = caveats
        self.listed = listed; self.seen = seen; self.userState = userState
    }

    /// One odd value never loses the role: an unknown priority is none, an unknown eligibility is unclear.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = (try? c.decode(String.self, forKey: .type)) ?? "job"
        company = try c.decode(String.self, forKey: .company)
        title = try c.decode(String.self, forKey: .title)
        url = try c.decode(String.self, forKey: .url)
        applyUrl = try? c.decodeIfPresent(String.self, forKey: .applyUrl)
        location = (try? c.decode(String.self, forKey: .location)) ?? ""
        eligibility = (try? c.decode(CareerEligibility.self, forKey: .eligibility)) ?? .unclear
        salaryText = try? c.decodeIfPresent(String.self, forKey: .salaryText)
        postedAt = try? c.decodeIfPresent(String.self, forKey: .postedAt)
        firstSeenAt = (try? c.decode(String.self, forKey: .firstSeenAt)) ?? ""
        priority = try? c.decodeIfPresent(CareerPriority.self, forKey: .priority)
        fitSummary = try? c.decodeIfPresent(String.self, forKey: .fitSummary)
        caveats = try? c.decodeIfPresent(String.self, forKey: .caveats)
        listed = (try? c.decode(Bool.self, forKey: .listed)) ?? true
        seen = (try? c.decode(Bool.self, forKey: .seen)) ?? false
        userState = (try? c.decode(CareerUserState.self, forKey: .userState)) ?? .open
    }

    /// When the cloud first found it.
    var foundDate: Date? { CareerDate.parse(firstSeenAt) }

    /// The link to open: the posting itself, which is the company's own page where it could be found.
    var link: URL? { URL(string: url).flatMap { $0.scheme == "https" ? $0 : nil } }

    func matches(_ filter: CareerFilter) -> Bool {
        switch filter {
        case .new: listed && userState == .open && !seen
        case .open: listed && userState == .open
        case .saved: userState == .saved
        case .dismissed: userState == .dismissed
        }
    }
}

nonisolated struct CareerCounts: Codable, Equatable, Sendable {
    var new = 0
    var open = 0
    var saved = 0
    var dismissed = 0

    func count(_ filter: CareerFilter) -> Int {
        switch filter { case .new: new; case .open: open; case .saved: saved; case .dismissed: dismissed }
    }

    init(new: Int = 0, open: Int = 0, saved: Int = 0, dismissed: Int = 0) { self.new = new; self.open = open; self.saved = saved; self.dismissed = dismissed }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        new = (try? c.decode(Int.self, forKey: .new)) ?? 0
        open = (try? c.decode(Int.self, forKey: .open)) ?? 0
        saved = (try? c.decode(Int.self, forKey: .saved)) ?? 0
        dismissed = (try? c.decode(Int.self, forKey: .dismissed)) ?? 0
    }

    /// The counts after one role changed (saved, dismissed, seen), without asking the cloud again.
    mutating func replace(_ old: CareerRole, with new: CareerRole) {
        for filter in CareerFilter.allCases {
            let delta = (new.matches(filter) ? 1 : 0) - (old.matches(filter) ? 1 : 0)
            switch filter { case .new: self.new += delta; case .open: open += delta; case .saved: saved += delta; case .dismissed: dismissed += delta }
        }
    }

    /// The counts of a list of roles, as the cloud counts them.
    init(of roles: [CareerRole]) {
        for filter in CareerFilter.allCases {
            let n = roles.filter { $0.matches(filter) }.count
            switch filter { case .new: new = n; case .open: open = n; case .saved: saved = n; case .dismissed: dismissed = n }
        }
    }
}

/// A list of roles under a filter, with the counts of every filter.
nonisolated struct CareerRoles: Decodable, Equatable, Sendable {
    var roles: [CareerRole]
    var counts: CareerCounts

    init(roles: [CareerRole], counts: CareerCounts) { self.roles = roles; self.counts = counts }

    /// The roles of a list as the cloud answers for a filter and a search: the strongest first (High, Medium, Low, not yet read), then the newest. Used where there is no cloud to ask.
    static func local(_ all: [CareerRole], filter: CareerFilter, search: String = "") -> CareerRoles {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = all.filter { role in
            role.matches(filter) && (text.isEmpty || [role.company, role.title, role.fitSummary ?? ""].contains { $0.localizedCaseInsensitiveContains(text) })
        }
        .sorted { a, b in
            if a.priority != b.priority { return (a.priority ?? .low, a.priority == nil ? 1 : 0) < (b.priority ?? .low, b.priority == nil ? 1 : 0) }
            return a.firstSeenAt > b.firstSeenAt
        }
        return CareerRoles(roles: shown, counts: CareerCounts(of: all))
    }
}

/// What Save, Dismiss or putting back answers: the role as it is now, and the counts.
nonisolated struct CareerActed: Decodable, Equatable, Sendable {
    var role: CareerRole
    var counts: CareerCounts
}

nonisolated struct CareerSeen: Decodable, Equatable, Sendable { var counts: CareerCounts }
nonisolated struct CareerDeleted: Decodable, Equatable, Sendable { var deleted: Int }
