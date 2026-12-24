import Foundation

/// Where Progress finds the notes of its goals. The defaults match how this vault is laid out; a vault can override them in its state file.
nonisolated struct GoalsSettings: Codable, Equatable, Sendable {
    /// The note the weekly goals check writes its results to: one JSON object (`GoalsDashboard`).
    var progressNote = "Areas/NoahOS/Tasks/Goals Progress.md"
    /// The folder the development plan is in (`<year> Development Plan.md`).
    var plannerFolder = "Planner"

    init() {}

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        progressNote = try c.decodeIfPresent(String.self, forKey: .progressNote) ?? progressNote
        plannerFolder = try c.decodeIfPresent(String.self, forKey: .plannerFolder) ?? plannerFolder
    }
}

/// How a goal, an area or the week stands: the words the weekly goals check uses for every `status` it writes.
nonisolated enum GoalsStatus: String, Sendable {
    case aligned, onTrack = "on_track", mixed, drifting, needsAttention = "needs_attention"

    var title: String {
        switch self {
        case .aligned: "Aligned"
        case .onTrack: "On track"
        case .mixed: "Mixed"
        case .drifting: "Drifting"
        case .needsAttention: "Needs attention"
        }
    }

    /// Whether it is good news: shown green, where the others are orange.
    var isGood: Bool { self == .aligned || self == .onTrack }
}

/// What the weekly goals check writes to the progress note, as far as Progress shows it. Every field the page can do without
/// may be missing, and one it does not know is ignored, so a note written by a newer or an older check still shows.
nonisolated struct GoalsDashboard: Decodable, Equatable, Sendable {
    /// An area of the development plan, ranked: `placement` 1 is the first priority and `weight` is how much it counts.
    struct Area: Decodable, Equatable, Sendable, Identifiable {
        let area: String
        let placement: Int
        let weight: Int
        var notes: String?
        var id: String { area }
    }

    struct DevelopmentPlan: Decodable, Equatable, Sendable {
        var year: Int?
        var title: String?
        var areasOfImprovement: [Area]?
    }

    struct Assessment: Decodable, Equatable, Sendable {
        var status: String?
        var summary: String?
    }

    /// The year's read (and the month's): a summary and its signals, each `Aligned: …` or `Drifting: …`.
    struct Read: Decodable, Equatable, Sendable {
        var summary: String?
        var signals: [String]?
    }

    struct WeeklyRead: Decodable, Equatable, Sendable {
        var whatMoved: [String]?
        var whatsOff: [String]?
        var whatToWatch: [String]?
    }

    struct Reflection: Decodable, Equatable, Sendable {
        var wins: [String]?
        var tensions: [String]?
        var learnings: [String]?
    }

    /// One area of improvement, as the week's check found it.
    struct Card: Decodable, Equatable, Sendable, Identifiable {
        let title: String
        var status: String?
        var signal: String?
        var id: String { title }
    }

    /// What the week's check says to focus on: what, and what to do about it (`action`, which says why too), with its `reason` and the area of improvement it is about (`relatedArea`) kept for other uses: Progress shows the title and the action.
    struct Focus: Decodable, Equatable, Sendable, Identifiable {
        let title: String
        var reason: String?
        var action: String?
        var relatedArea: String?
        var id: String { title }
    }

    struct Habit: Decodable, Equatable, Sendable {
        let name: String
        var completedCurrentWeek = 0, possibleCurrentWeek = 0
        var completedMonthToDate = 0, possibleMonthToDate = 0
        var completedYearToDate = 0, possibleYearToDate = 0

        private enum CodingKeys: String, CodingKey {
            case name, completedCurrentWeek, possibleCurrentWeek, completedMonthToDate, possibleMonthToDate, completedYearToDate, possibleYearToDate
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            completedCurrentWeek = try c.decodeIfPresent(Int.self, forKey: .completedCurrentWeek) ?? 0
            possibleCurrentWeek = try c.decodeIfPresent(Int.self, forKey: .possibleCurrentWeek) ?? 0
            completedMonthToDate = try c.decodeIfPresent(Int.self, forKey: .completedMonthToDate) ?? 0
            possibleMonthToDate = try c.decodeIfPresent(Int.self, forKey: .possibleMonthToDate) ?? 0
            completedYearToDate = try c.decodeIfPresent(Int.self, forKey: .completedYearToDate) ?? 0
            possibleYearToDate = try c.decodeIfPresent(Int.self, forKey: .possibleYearToDate) ?? 0
        }
    }

    struct Coverage: Decodable, Equatable, Sendable {
        var yearToDateReviewedDays: Int?
        var yearToDatePossibleDays: Int?
    }

    struct Sources: Decodable, Equatable, Sendable {
        var developmentPlanPath: String?
    }

    /// When the check was made (ISO 8601), and the days it covers (`2026-12-07`).
    let generatedAt: String?
    let periodStart: String
    let periodEnd: String
    var developmentPlan: DevelopmentPlan?
    var weeklyAssessment: Assessment?
    var thisWeeksFocus: [Focus]?
    /// The check's overview of the week's foci, in a few sentences: what the phone's This Week's Focus card says, the foci themselves being under it.
    var thisWeeksFocusSummary: String?
    var yearRead: Read?
    var weeklyRead: WeeklyRead?
    var weeklyReflection: Reflection?
    var categoryAlignmentCards: [Card]?
    var habits: [Habit]?
    var journalCoverage: Coverage?
    var sourceStatus: Sources?

    var weekStatus: GoalsStatus? { weeklyAssessment?.status.flatMap(GoalsStatus.init(rawValue:)) }

    /// What the week's three columns show: the reflection's wins, tensions and learnings, and, where the check wrote none, what moved,
    /// what is off and what to watch.
    var wins: [String] { weeklyReflection?.wins.nonEmpty ?? weeklyRead?.whatMoved ?? [] }
    var tensions: [String] { weeklyReflection?.tensions.nonEmpty ?? weeklyRead?.whatsOff ?? [] }
    var learnings: [String] { weeklyReflection?.learnings.nonEmpty ?? weeklyRead?.whatToWatch ?? [] }
}

private extension Optional where Wrapped == [String] {
    var nonEmpty: [String]? { self?.isEmpty == false ? self : nil }
}

/// The progress note: the dashboard as JSON, bare as the check writes it, in a code fence, or in the comment the app of old wrote.
nonisolated enum GoalsProgressNote {
    enum Reading: Equatable, Sendable {
        case ready(GoalsDashboard)
        /// What is wrong with the note, in words for the person.
        case unreadable(String)
    }

    private static let comment = try! NSRegularExpression(pattern: #"<!--\s*noahos-goals-dashboard\s*([\s\S]*?)\s*-->"#, options: .caseInsensitive)
    private static let fence = try! NSRegularExpression(pattern: #"```json\s*([\s\S]*?)\s*```"#, options: .caseInsensitive)

    static func read(_ markdown: String) -> Reading {
        let payload = capture(comment, in: markdown) ?? capture(fence, in: markdown) ?? markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else { return .unreadable("The note is empty.") }
        do {
            return .ready(try JSONDecoder().decode(GoalsDashboard.self, from: Data(payload.utf8)))
        } catch let DecodingError.keyNotFound(key, _) {
            return .unreadable("The note has no “\(key.stringValue)”.")
        } catch let DecodingError.dataCorrupted(context) where context.codingPath.isEmpty {
            return .unreadable("The note is not valid JSON.")
        } catch {
            return .unreadable("The note is not a goals check as Progress reads it.")
        }
    }

    private static func capture(_ pattern: NSRegularExpression, in text: String) -> String? {
        let ns = text as NSString
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let found = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return found.isEmpty ? nil : found
    }
}
