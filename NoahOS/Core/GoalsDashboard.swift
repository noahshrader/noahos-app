import Foundation

/// Where Home finds the notes of its goals. The defaults match how this workspace is laid out; a workspace can override them in its state file.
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

/// How an area stands: the words the weekly goals check uses for every `status` it writes. A status it does not know is not shown.
nonisolated enum GoalsStatus: String, Sendable {
    case aligned, onTrack = "on_track", mixed, drifting, needsAttention = "needs_attention", notAssessed = "not_assessed"

    /// Whether it is good news, a concern, or neither (mixed, or not assessed for want of evidence): how Home colours the word, faintly.
    enum Tone: Sendable { case good, concern, neutral }

    var title: String {
        switch self {
        case .aligned: "Aligned"
        case .onTrack: "On track"
        case .mixed: "Mixed"
        case .drifting: "Drifting"
        case .needsAttention: "Needs attention"
        case .notAssessed: "Not assessed"
        }
    }

    var tone: Tone {
        switch self {
        case .aligned, .onTrack: .good
        case .drifting, .needsAttention: .concern
        case .mixed, .notAssessed: .neutral
        }
    }
}

/// How an area moved since the review before, as the check writes it in a card's `change`.
nonisolated enum GoalsChange: String, Sendable {
    case improved, unchanged, declined, noNewEvidence = "no_new_evidence"

    /// What Home says of it beside the status; nothing where there was no new evidence (the status says so, or the area was not assessed).
    var title: String? {
        switch self {
        case .improved: "Improved"
        case .unchanged: "Unchanged"
        case .declined: "Declined"
        case .noNewEvidence: nil
        }
    }
}

/// What the weekly goals check writes to the progress note, as far as Home shows it. Every field Home can do without may be missing, and one it
/// does not know is ignored, so a note written by a newer or an older check still shows.
nonisolated struct GoalsDashboard: Decodable, Equatable, Sendable {
    /// An area of the development plan, ranked: `placement` 1 is the first priority and `weight` is how much it counts (a priority, never a measure of progress).
    struct Area: Decodable, Equatable, Sendable, Identifiable {
        let area: String
        let placement: Int
        let weight: Int
        var notes: String?
        var id: String { area }
        /// What Home calls it: `GoalsDashboard.label(of:)`.
        var label: String { GoalsDashboard.label(of: area) }
    }

    struct DevelopmentPlan: Decodable, Equatable, Sendable {
        var year: Int?
        var title: String?
        var areasOfImprovement: [Area]?
    }

    /// The year's read: a sentence or two (`shortSummary`), which Home opens with; the long `summary` is what a check before it wrote, which Home shows in its place.
    /// A `headline` in a file from before Home dropped it is not read.
    struct Read: Decodable, Equatable, Sendable {
        var shortSummary: String?
        var summary: String?

        /// What Home says of the year.
        var text: String? { shortSummary ?? summary }
    }

    /// Last week's developmental review: what was done well and what could be better, each an observation of the check's.
    struct WeeklyReview: Decodable, Equatable, Sendable {
        var periodStart: String?
        var periodEnd: String?
        var strengths: [Observation]?
        var improvements: [Observation]?
    }

    /// One priority of the week: a short `headline` and, under it, a `summary` that says more where the headline needs it. A check before headlines wrote a priority as one plain string, which is
    /// read as a summary with no headline.
    struct FocusItem: Decodable, Equatable, Sendable {
        var headline: String?
        var summary: String?

        init(headline: String? = nil, summary: String? = nil) {
            self.headline = headline
            self.summary = summary
        }

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                self.init(summary: text)
            } else {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                self.init(headline: try values.decodeIfPresent(String.self, forKey: .headline), summary: try values.decodeIfPresent(String.self, forKey: .summary))
            }
        }

        private enum CodingKeys: String, CodingKey { case headline, summary }
    }

    /// One observation of the review: a short headline and what is under it (`bullets`, or the paragraph, `summary`, which Home shows where there are none), then the evidence: the assessment (shown where there is no summary, in an older file), an example
    /// from the week, why it matters to the plan, the notes it rests on, and how sure the check is.
    struct Observation: Decodable, Equatable, Sendable {
        var headline: String?
        var summary: String?
        var bullets: [String]?
        var assessment: String?
        var example: String?
        var whyItMatters: String?
        var sourcePaths: [String]?
        var confidence: String?

        /// The paragraph Home shows under the headline: the `summary`, or, in a file from before there were summaries, the `assessment` alone (never the evidence joined to it).
        var paragraph: String? { summary ?? assessment }
        /// The points Home shows under the headline instead of the paragraph, where the check wrote any: the `bullets`, less any that are blank.
        var points: [String] { GoalsDashboard.written(bullets) }
    }

    /// One area of improvement, as the week's check found it: how it stands against the area's goals (`signal`), how it moved, the evidence and its notes, and what to consider next, if anything.
    struct Card: Decodable, Equatable, Sendable, Identifiable {
        let title: String
        var status: String?
        var signal: String?
        var change: String?
        var evidence: [String]?
        var sourcePaths: [String]?
        var nextConsideration: String?
        var considerations: [String]?
        var id: String { title }
        /// What Home calls it: `GoalsDashboard.label(of:)`.
        var label: String { GoalsDashboard.label(of: title) }
        var goalsStatus: GoalsStatus? { status.flatMap(GoalsStatus.init(rawValue:)) }
        var goalsChange: GoalsChange? { change.flatMap(GoalsChange.init(rawValue:)) }
        /// What Home lists under the card's rule: the `considerations`, or, in a file from before there were several, the `nextConsideration` alone.
        var consideringNext: [String] {
            let listed = GoalsDashboard.written(considerations)
            return listed.isEmpty ? GoalsDashboard.written(nextConsideration.map { [$0] }) : listed
        }
    }

    /// The lines of a list the check wrote, less any that are blank.
    private static func written(_ lines: [String]?) -> [String] { (lines ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

    /// What Home calls an area: its title less the plan's "Extraordinary" ("Extraordinary Mental Power" is Mental Power). The title itself is the plan's, and is not changed.
    static func label(of title: String) -> String { title.hasPrefix(labelPrefix) ? String(title.dropFirst(labelPrefix.count)) : title }
    private static let labelPrefix = "Extraordinary "

    /// Every card, in the order the plan ranks its areas (`areas`, the first priority first), then any card for an area the plan does not rank, as the check wrote them. An area the check
    /// wrote no card for has none: nothing is made up for it.
    func cards(inOrderOf areas: [Area]) -> [Card] {
        let cards = categoryAlignmentCards ?? []
        let ranked = areas.compactMap { area in cards.first { $0.title == area.area } }
        return ranked + cards.filter { card in !areas.contains { $0.area == card.title } }
    }

    /// How many of the plan's areas are its focus: the first three, which Home sets apart.
    static let priorityCount = 3

    /// `cards(inOrderOf:)` in two: the cards of the plan's first `priorityCount` areas, and the rest in their order. An area of the first that the check wrote no card for has none, and the
    /// next area does not take its place.
    func priorityCards(inOrderOf areas: [Area]) -> (priority: [Card], others: [Card]) {
        let titles = Set(areas.prefix(Self.priorityCount).map(\.area))
        let all = cards(inOrderOf: areas)
        return (all.filter { titles.contains($0.title) }, all.filter { !titles.contains($0.title) })
    }

    /// When the check was made (ISO 8601), and the days it covers (`2026-12-07`).
    let generatedAt: String?
    let periodStart: String
    let periodEnd: String
    var developmentPlan: DevelopmentPlan?
    /// What the week's check says to do: one to three priorities, each a short headline and, where it needs more, a sentence or two under it.
    var thisWeeksFocus: [FocusItem]?
    /// Small, concrete tasks the check found in the week (a follow-up promised in a meeting, a step an observation points to), for the Tasks view to suggest (`TaskSuggestion`).
    var suggestedTasks: [TaskSuggestion]?
    var thisWeeksFocusHeadline: String?
    var thisWeeksFocusSummary: String?
    var yearRead: Read?
    var weeklyReview: WeeklyReview?
    var categoryAlignmentCards: [Card]?
    var habits: [Habit]?
    var habitTrend: HabitTrend?
    var habitCoverage: HabitCoverage?

    /// The days of the latest week that had a habit record, as the check counted them (the days not counted are not misses); nil where it did not say.
    var daysRecorded: Int? { habitCoverage?.currentWeekHabitDays }

    /// The year of the plan the check was made against (the year its review period ends in, where the check names none).
    var planYear: Int? { developmentPlan?.year ?? Int(periodEnd.prefix(4)) }

    /// The week the focus is for: the seven days after the review period ends (`2026-12-28` to `2027-01-03` after a review ending `2026-12-27`); nil for an end that is not a day.
    var focusPeriod: (start: String, end: String)? {
        guard let end = CalendarDay(key: periodEnd) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        return (end.adding(days: 1, in: calendar).key, end.adding(days: 7, in: calendar).key)
    }

    /// The days last week's review covers: its own, or the check's.
    var reviewPeriod: (start: String, end: String) { (weeklyReview?.periodStart ?? periodStart, weeklyReview?.periodEnd ?? periodEnd) }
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
            return .unreadable("The note is not a goals check as Home reads it.")
        }
    }

    private static func capture(_ pattern: NSRegularExpression, in text: String) -> String? {
        let ns = text as NSString
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let found = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return found.isEmpty ? nil : found
    }
}
