import Testing
import Foundation
@testable import NoahOSCore

/// Home's goals data, from invented notes (never the person's own).
@Suite struct GoalsTests {
    private let json = """
    {
      "generatedAt": "2026-12-14T13:29:00Z", "periodStart": "2026-12-07", "periodEnd": "2026-12-13",
      "developmentPlan": {"year": 2026, "title": "Sample Plan"},
      "thisWeeksFocusHeadline": "Protect your evenings",
      "thisWeeksFocusSummary": "Protect your evenings and write a little each day.",
      "thisWeeksFocus": [{"headline": "Stop work at nine", "summary": "Sleep slipped."}, "Write daily."],
      "yearRead": {"headline": "Writing moves, sleep doesn't", "shortSummary": "Reading is steady; sleep is the gap.", "summary": "On the whole aligned.", "signals": ["Aligned: reading"]},
      "weeklyReview": {"periodStart": "2026-12-07", "periodEnd": "2026-12-13",
        "strengths": [{"headline": "Asked early", "summary": "You asked for input before deciding, which kept the work from being redone.", "assessment": "You asked for input first.", "example": "In the review.", "whyItMatters": "The plan asks for it.", "sourcePaths": ["Meetings/A.md"], "confidence": "high"}],
        "improvements": [], "commitments": [{"text": "Send it", "owner": "Sam", "status": "pending"}]},
      "habits": [
        {"name": "Diet", "completedCurrentWeek": 5, "possibleCurrentWeek": 7, "completedYearToDate": 20, "possibleYearToDate": 40},
        {"name": "Sleep", "completedCurrentWeek": 2, "possibleCurrentWeek": 7, "completedYearToDate": 10, "possibleYearToDate": 40},
        {"name": "Yoga", "completedCurrentWeek": 7, "possibleCurrentWeek": 7, "completedYearToDate": 40, "possibleYearToDate": 40}
      ],
      "habitCoverage": {"currentWeekHabitDays": 6, "missingDays": ["2026-12-09"]},
      "somethingNew": {"a": 1}
    }
    """

    private func dashboard(_ text: String) throws -> GoalsDashboard {
        guard case .ready(let dashboard) = GoalsProgressNote.read(text) else { throw Failure() }
        return dashboard
    }
    private func bare(_ fields: String = "") throws -> GoalsDashboard {
        try dashboard(#"{"periodStart": "2026-12-07", "periodEnd": "2026-12-13""# + (fields.isEmpty ? "" : ", " + fields) + "}")
    }
    private struct Failure: Error {}

    // MARK: Reading the note

    @Test func aBareJSONNoteIsRead() throws {
        let d = try dashboard(json)
        #expect(d.periodEnd == "2026-12-13" && d.developmentPlan?.year == 2026)
    }

    @Test func theFocusIsForTheWeekAfterTheReview() throws {
        #expect(try bare().focusPeriod! == ("2026-12-14", "2026-12-20"))
        #expect(try dashboard(#"{"periodStart": "2026-12-21", "periodEnd": "2026-12-27"}"#).focusPeriod! == ("2026-12-28", "2027-01-03"))      // across the year
        #expect(try dashboard(#"{"periodStart": "x", "periodEnd": "soon"}"#).focusPeriod == nil)
    }

    @Test func aFencedAndACommentedNoteAreRead() throws {
        #expect(try dashboard("# Goals\n\n```json\n\(json)\n```\n").periodStart == "2026-12-07")
        #expect(try dashboard("<!-- noahos-goals-dashboard\n\(json)\n-->").periodStart == "2026-12-07")
    }

    @Test func aNoteThatCannotBeReadSaysWhy() {
        #expect(GoalsProgressNote.read("  \n") == .unreadable("The note is empty."))
        #expect(GoalsProgressNote.read("not json") == .unreadable("The note is not valid JSON."))
        #expect(GoalsProgressNote.read(#"{"periodStart": "2026-12-07"}"#) == .unreadable("The note has no “periodEnd”."))
    }

    @Test func theYearsShortSummaryIsWhatHomeSaysAndTheSummaryIsWhatABeforeItDid() throws {
        let read = try #require(try dashboard(json).yearRead)
        #expect(read.shortSummary == "Reading is steady; sleep is the gap." && read.summary == "On the whole aligned." && read.text == read.shortSummary)
        #expect(try bare(#""yearRead": {"summary": "Old."}"#).yearRead?.text == "Old.")   // a check before it
    }

    @Test func theWeeksFocusIsReadAsPlainSentences() throws {
        let d = try dashboard(json)
        #expect(d.thisWeeksFocus == [.init(headline: "Stop work at nine", summary: "Sleep slipped."), .init(summary: "Write daily.")])   // a priority is a headline and a summary, or, before headlines, one string
        #expect(d.thisWeeksFocusHeadline == "Protect your evenings" && d.thisWeeksFocusSummary == "Protect your evenings and write a little each day.")
        #expect(try bare().thisWeeksFocus == nil && bare().thisWeeksFocusHeadline == nil && bare().thisWeeksFocusSummary == nil)
    }

    // MARK: Last week's review

    @Test func theReviewsObservationsAreReadWhole() throws {
        let d = try dashboard(json)
        let strength = try #require(d.weeklyReview?.strengths?.first)
        #expect(strength.headline == "Asked early" && strength.assessment == "You asked for input first." && strength.example == "In the review.")
        #expect(strength.whyItMatters == "The plan asks for it." && strength.sourcePaths == ["Meetings/A.md"] && strength.confidence == "high")
        #expect(strength.summary == "You asked for input before deciding, which kept the work from being redone.")
        #expect(d.weeklyReview?.improvements == [])      // none is none: nothing is made up to match the strengths
        #expect(try bare().weeklyReview == nil)      // a check before the review
    }

    @Test func anObservationShowsItsSummaryOrElseItsAssessmentAlone() throws {
        let observations = try #require(try dashboard(json).weeklyReview?.strengths)
        #expect(observations.first?.paragraph == "You asked for input before deciding, which kept the work from being redone.")
        let older = try bare(#""weeklyReview": {"strengths": [{"headline": "H", "assessment": "A.", "example": "E.", "whyItMatters": "W."}, {"headline": "Only"}]}"#).weeklyReview?.strengths
        #expect(older?.first?.paragraph == "A.")      // the example and why it matters are evidence, not appended
        #expect(older?.last?.paragraph == nil)
    }

    @Test func reviewBulletsAndLifeAreaConsiderationsAreReadAlongsideLegacyFields() throws {
        let d = try bare(#"""
        "weeklyReview": {"strengths": [{"headline": "Asked early", "bullets": ["Invited input.", "  ", "Avoided rework."], "summary": "Older display."}, {"headline": "Older", "summary": "Just a paragraph."}]},
        "categoryAlignmentCards": [{"title": "Family", "considerations": ["Make time together."], "nextConsideration": "Older display."}, {"title": "Health", "nextConsideration": "Walk daily."}, {"title": "Work", "considerations": [""]}]
        """#)
        let strengths = try #require(d.weeklyReview?.strengths), cards = try #require(d.categoryAlignmentCards)
        #expect(strengths[0].points == ["Invited input.", "Avoided rework."])      // blank points are dropped
        #expect(strengths[0].paragraph == "Older display.")      // the older field is still read
        #expect(strengths[1].points.isEmpty)      // no points: Home shows the paragraph
        #expect(cards[0].consideringNext == ["Make time together."])      // the list wins over the older single one
        #expect(cards[1].consideringNext == ["Walk daily."])      // a file from before there were several
        #expect(cards[2].consideringNext.isEmpty)
    }

    @Test func theDaysRecordedAreTheChecksCoverageOfTheWeek() throws {
        #expect(try dashboard(json).daysRecorded == 6)
        #expect(try bare().daysRecorded == nil)      // not said: no count is made up
        #expect(try bare(#""habitCoverage": {"currentWeekHabitDays": 0}"#).daysRecorded == 0)
    }

    @Test func theReviewsDatesAreItsOwnOrTheChecks() throws {
        #expect(try bare(#""weeklyReview": {"periodStart": "2026-12-01", "periodEnd": "2026-12-06"}"#).reviewPeriod == ("2026-12-01", "2026-12-06"))
        #expect(try bare().reviewPeriod == ("2026-12-07", "2026-12-13"))
    }

    // MARK: Life areas

    @Test func everyCardIsShownInThePlansOrderUnderItsFriendlyName() throws {
        let d = try bare(#"""
        "categoryAlignmentCards": [
          {"title": "Extraordinary Family Life", "status": "aligned", "change": "unchanged"},
          {"title": "Extraordinary Mental Power", "status": "needs_attention", "change": "improved", "nextConsideration": "Decide first.", "sourcePaths": ["a.md"], "evidence": ["one"]},
          {"title": "Side Quest", "status": "not_assessed", "change": "no_new_evidence"},
          {"title": "Extraordinary Product Design", "status": "brilliant"}]
        """#)
        func area(_ name: String, _ placement: Int) -> GoalsDashboard.Area { .init(area: name, placement: placement, weight: 8 - placement) }
        let ranked = [area("Extraordinary Mental Power", 1), area("Extraordinary Product Design", 2), area("Extraordinary Physical Power", 3), area("Extraordinary Family Life", 4)]
        let cards = d.cards(inOrderOf: ranked)
        #expect(cards.map(\.title) == ["Extraordinary Mental Power", "Extraordinary Product Design", "Extraordinary Family Life", "Side Quest"])      // Physical Power has no card: none is made up
        #expect(cards.map(\.label) == ["Mental Power", "Product Design", "Family Life", "Side Quest"] && ranked[0].label == "Mental Power")
        #expect(cards.map(\.goalsStatus) == [.needsAttention, nil, .aligned, .notAssessed])      // a status the app does not know is not shown
        #expect(cards.map { $0.goalsChange?.title } == ["Improved", nil, "Unchanged", nil])      // no new evidence: the status says so
        #expect(cards[0].nextConsideration == "Decide first." && cards[0].sourcePaths == ["a.md"] && cards[0].evidence == ["one"] && cards[1].nextConsideration == nil)
        #expect(d.cards(inOrderOf: []).count == 4)      // no plan ranks them: as the check wrote them
        let split = d.priorityCards(inOrderOf: ranked)      // the first three areas: Physical Power is one, with no card, and Family Life (fourth) is not promoted to its place
        #expect(split.priority.map(\.title) == ["Extraordinary Mental Power", "Extraordinary Product Design"] && split.others.map(\.title) == ["Extraordinary Family Life", "Side Quest"])
        #expect(d.priorityCards(inOrderOf: []).priority.isEmpty && d.priorityCards(inOrderOf: []).others.count == 4)
    }

    @Test func statusesAreGoodNewsAConcernOrNeither() {
        #expect([GoalsStatus.aligned, .onTrack].allSatisfy { $0.tone == .good })
        #expect([GoalsStatus.drifting, .needsAttention].allSatisfy { $0.tone == .concern })
        #expect([GoalsStatus.mixed, .notAssessed].allSatisfy { $0.tone == .neutral } && GoalsStatus.notAssessed.title == "Not assessed")
    }

    @Test func eachAreaHasASymbolOfItsOwn() {
        let titles = ["Mental Power", "Product Design", "Physical Power", "Financial Power", "Family Life", "Contribution", "Relationships"].map { "Extraordinary " + $0 }
        #expect(titles.map(Planner.areaSymbol(for:)) == ["brain.head.profile", "pencil.and.outline", "heart", "chart.line.uptrend.xyaxis", "house", "hands.sparkles", "person.2"])
        #expect(Planner.areaSymbol(for: "Gardening") == "circle.grid.2x2")
    }

    // MARK: Habits

    private let trend = #"""
    "habitTrend": {"yearToDateRate": 0.081, "weeks": [
      {"periodStart": "2026-12-14", "periodEnd": "2026-12-20", "completed": 2, "possible": 24, "rate": 0.0833},
      {"periodStart": "2026-11-02", "periodEnd": "2026-11-08", "completed": 0, "possible": 0},
      {"periodStart": "2026-12-21", "periodEnd": "2026-12-27", "completed": 3, "possible": 24, "daysWithRecords": 6, "daysInWindow": 7,
       "byHabit": {"Sleep": {"completed": 1, "possible": 6}, "Diet": {"completed": 2, "possible": 6}, "Yoga": {"completed": 6, "possible": 6}}, "note": "Sunday was still open."}
    ]}
    """#

    @Test func theTrendIsTheWeeksTheCheckCountedInTheOrderTheyRan() throws {
        let d = try bare(trend)
        #expect(d.habitWeeks.map(\.periodStart) == ["2026-12-14", "2026-12-21"])      // a week with nothing that could be done has no rate: it is not drawn as zero
        #expect(d.habitWeeks.map(\.consistency) == [0.0833, 0.125])      // the rate written, or the one its counts give
        let many = (1...10).map { #"{"periodStart": "2026-10-\#(String(format: "%02d", $0))", "periodEnd": "x", "completed": 1, "possible": 2}"# }.joined(separator: ",")
        #expect(try bare(#""habitTrend": {"weeks": [\#(many)]}"#).habitWeeks.map(\.periodStart).first == "2026-10-03")      // the last eight
        #expect(try bare().habitWeeks.isEmpty)
        let shares = try bare(trend).habitWeeks[1].shares      // by habit: each its days done of every habit's possible days, so they add up to the week's rate
        #expect(shares.map(\.habit) == ["Diet", "Sleep"] && shares.map(\.share) == [2.0 / 24, 1.0 / 24])
        #expect(try bare(trend).habitWeeks[0].shares.map(\.habit) == [GoalsDashboard.allHabits] && bare(trend).habitWeeks[0].shares.map(\.share) == [0.0833])      // not by habit: the whole rate
    }

    @Test func theLatestWeekShowsEachHabit() throws {
        let latest = try bare(trend).latestHabits
        #expect(latest.map(\.name) == ["Diet", "Sleep"])      // in their order; a habit the check does not count is left out
        #expect(latest.map(\.count) == [HabitCount(completed: 2, possible: 6), HabitCount(completed: 1, possible: 6)])
        #expect(GoalsDashboard.total(of: latest) == HabitCount(completed: 3, possible: 12))      // the habits it counts, together
        #expect(try dashboard(json).latestHabits.map(\.count) == [HabitCount(completed: 5, possible: 7), HabitCount(completed: 2, possible: 7)])      // no trend: the week the check's totals cover
        #expect(try bare().latestHabits.isEmpty)
    }

    @Test func theYearsRateIsTheChecksOrItsTotals() throws {
        #expect(try bare(trend).habitYearToDateRate == 0.081)
        #expect(try dashboard(json).habitYearToDateRate == 30.0 / 80)      // Diet and Sleep; Yoga is not counted
        #expect(try bare().habitYearToDateRate == nil)
        #expect(GoalsDashboard.percent(0.081) == 8 && GoalsDashboard.percent(1.4) == 100 && GoalsDashboard.percent(-1) == 0)
        #expect(HabitCount(completed: 3, possible: 0).rate == nil)
    }

    // MARK: Dates

    @Test func datesAreShownShort() {
        let us = Locale(identifier: "en_US")
        #expect(GoalsDates.range("2026-12-07", "2026-12-13", locale: us) == "Dec 7 – Dec 13")
        #expect(GoalsDates.range("soon", "2026-12-13", locale: us) == "soon – Dec 13")
    }

    // MARK: The plan

    private let plan = """
    # Sample Plan

    ## Focus Areas
    - Something else

    ## Areas of Improvement
    | Area | Placement | Notes |
    | --- | --- | --- |
    | [[Writing]] | 2 | **Daily** |
    | Health | 1 | |
    | Craft | 3 | Slow |

    ## Later
    | Area | Placement |
    | --- | --- |
    | Ignored | 1 |
    """

    @Test func thePlansAreasAreRankedAndWeighted() {
        let areas = GoalsPlan.areas(in: plan)
        #expect(areas.map(\.area) == ["Health", "Writing", "Craft"])
        #expect(areas.map(\.weight) == [3, 2, 1])
        #expect(areas[1].notes == "Daily" && areas[0].notes == nil)
        #expect(GoalsPlan.areas(in: "## Areas of Improvement\n\nNo table.").isEmpty)
        #expect(GoalsPlan.areas(in: "| Area | Placement |\n| - | - |\n| A | 1 |").isEmpty)   // not under the heading
    }

    @Test func aPinnedPlanIsChosenBeforeThePlanOfTheYearAndThatBeforeOthers() {
        let notes = ["2025 Development Plan", "2026 Development Plan", "2026 Daily Regimen Development Plan", "Journal", "Development Plan"].map { NoteRecord.stub("Planner/\($0).md") }
        func chosen(_ year: Int, pinned: Set<String> = []) -> String? { GoalsPlan.note(among: notes, year: year, pinned: pinned)?.title }
        #expect(chosen(2026) == "2026 Development Plan")
        #expect(chosen(2027) == "2025 Development Plan")
        #expect(chosen(2026, pinned: ["Planner/Development Plan.md"]) == "Development Plan")      // the one the person pinned, whatever its name
        #expect(chosen(2026, pinned: ["Planner/2026 Daily Regimen Development Plan.md", "Planner/Journal.md"]) == "2026 Development Plan")      // pinned, but not a plan
        #expect(GoalsPlan.note(among: [.stub("Planner/Journal.md")], year: 2026, pinned: []) == nil)
    }

    @Test func theViewsContentFollowsThePlanAndFallsBackToTheNote() throws {
        #expect(GoalsContent.make(progress: nil, plan: { _ in nil }) == .missing)
        #expect(GoalsContent.make(progress: "nope", plan: { _ in nil }) == .unreadable("The note is not valid JSON."))
        var asked: Int?
        guard case .ready(_, let live) = GoalsContent.make(progress: json, plan: { asked = $0; return plan }) else { throw Failure() }
        #expect(asked == 2026 && live.count == 3)
        guard case .ready(_, let stored) = GoalsContent.make(progress: json, plan: { _ in nil }) else { throw Failure() }
        #expect(stored.isEmpty)   // this sample note stores none
    }

    @Test func theAreasStoredInTheCheckAreRankedToo() throws {
        let stored = #"{"periodStart": "2026-12-07", "periodEnd": "2026-12-13", "developmentPlan": {"areasOfImprovement": [{"area": "B", "placement": 2, "weight": 1}, {"area": "A", "placement": 1, "weight": 2}]}}"#
        guard case .ready(_, let areas) = GoalsContent.make(progress: stored, plan: { _ in nil }) else { throw Failure() }
        #expect(areas.map(\.area) == ["A", "B"])
    }

    // MARK: Settings

    @Test func theNotesTheViewReadsFollowRenamesAndMoves() throws {
        var state = WorkspaceState()
        #expect(state.goals.progressNote == "Areas/NoahOS/Tasks/Goals Progress.md")
        state.renamed("Areas/NoahOS/Tasks/Goals Progress.md", to: "Areas/NoahOS/Tasks/Goals.md")
        #expect(state.goals.progressNote == "Areas/NoahOS/Tasks/Goals.md")
        state.movedFolder(from: "Areas/NoahOS", to: "NoahOS")
        #expect(state.goals.progressNote == "NoahOS/Tasks/Goals.md")
        state.movedFolder(from: "Planner", to: "Plans")
        #expect(state.goals.plannerFolder == "Plans")
        let decoded = try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"goals": {"plannerFolder": 3}}"#.utf8))
        #expect(decoded.goals == GoalsSettings())   // what cannot be read is the default
    }
}
