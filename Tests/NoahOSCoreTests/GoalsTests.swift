import Testing
import Foundation
@testable import NoahOSCore

/// Home's goals data, from invented notes (never the person's own).
@Suite struct GoalsTests {
    private let json = """
    {
      "generatedAt": "2026-12-14T13:29:00Z", "periodStart": "2026-12-07", "periodEnd": "2026-12-13",
      "developmentPlan": {"year": 2026, "title": "Sample Plan"},
      "weeklyAssessment": {"status": "mixed", "summary": "A steady week with one slip."},
      "weeklyReflection": {"wins": ["Wrote daily"], "tensions": [], "learnings": ["Evenings are hard"]},
      "weeklyRead": {"whatMoved": ["Moved fallback"], "whatsOff": ["Off fallback"], "whatToWatch": ["Watch fallback"]},
      "yearRead": {"summary": "On the whole aligned.", "signals": ["Aligned: reading", "Drifting: sleep"]},
      "habits": [
        {"name": "Diet", "completedCurrentWeek": 5, "possibleCurrentWeek": 7, "completedMonthToDate": 20, "possibleMonthToDate": 28},
        {"name": "Sleep", "completedCurrentWeek": 2, "possibleCurrentWeek": 7},
        {"name": "Yoga", "completedCurrentWeek": 7, "possibleCurrentWeek": 7}
      ],
      "somethingNew": {"a": 1}
    }
    """

    private func dashboard(_ text: String) throws -> GoalsDashboard {
        guard case .ready(let dashboard) = GoalsProgressNote.read(text) else { throw Failure() }
        return dashboard
    }
    private struct Failure: Error {}

    // MARK: Reading the note

    @Test func aBareJSONNoteIsRead() throws {
        let d = try dashboard(json)
        #expect(d.periodEnd == "2026-12-13" && d.weekStatus == .mixed && d.developmentPlan?.year == 2026)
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

    @Test func theWeeksColumnsFallBackToTheWeeklyRead() throws {
        let d = try dashboard(json)
        #expect(d.wins == ["Wrote daily"] && d.learnings == ["Evenings are hard"])
        #expect(d.tensions == ["Off fallback"])   // the reflection's list is empty
    }

    // MARK: Habits

    @Test func habitBarsSumTheFourHabitsAndIgnoreOthers() throws {
        let week = try dashboard(json).habitWindows[0]
        #expect(week.label == "Past week" && week.completed == 7 && week.possible == 14 && week.percent == 50)
        #expect(week.segments.map(\.name) == ["Diet", "Sleep"])
        #expect(week.segments.map(\.share) == [5.0 / 14, 2.0 / 14])
        #expect(try dashboard(json).habitWindows[2].possible == 0)   // nothing written for the year
        #expect(HabitWindow.percent(3, of: 0) == 0 && HabitWindow.percent(9, of: 4) == 100)
    }

    // MARK: Signals and dates

    @Test func signalsGroupUnderTheirWord() {
        let groups = GoalsSignals.groups(["Drifting: sleep", "aligned: reading", "Aligned: writing", "Other"])
        #expect(groups.map(\.label) == ["Aligned", "Drifting", nil])
        #expect(groups[0].items == ["reading", "writing"] && groups[2].items == ["Other"])
        #expect(GoalsSignals.groups(["a", "b"]) == [.init(label: nil, items: ["a", "b"])])
        #expect(GoalsSignals.groups([]).isEmpty)
    }

    @Test func datesAreShownShort() {
        let us = Locale(identifier: "en_US")
        #expect(GoalsDates.range("2026-12-07", "2026-12-13", locale: us) == "Dec 7 – Dec 13")
        #expect(GoalsDates.range("soon", "2026-12-13", locale: us) == "soon – Dec 13")
        #expect(GoalsDates.timestamp(nil) == "Never" && GoalsDates.timestamp("yesterday") == "Never")
        #expect(GoalsDates.timestamp("2026-12-14T13:29:00.000Z", locale: us).hasPrefix("Dec 14, 2026"))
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

    @Test func thePlanOfTheYearIsChosenBeforeOthers() {
        let titles = ["2025 Development Plan", "2026 Development Plan", "2026 Daily Regimen Development Plan", "Journal"]
        #expect(GoalsPlan.note(among: titles, year: 2026) == "2026 Development Plan")
        #expect(GoalsPlan.note(among: titles, year: 2027) == "2025 Development Plan")
        #expect(GoalsPlan.note(among: ["Journal"], year: 2026) == nil)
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
        var state = VaultState()
        #expect(state.goals.progressNote == "Areas/NoahOS/Tasks/Goals Progress.md")
        state.renamed("Areas/NoahOS/Tasks/Goals Progress.md", to: "Areas/NoahOS/Tasks/Goals.md")
        #expect(state.goals.progressNote == "Areas/NoahOS/Tasks/Goals.md")
        state.movedFolder(from: "Areas/NoahOS", to: "NoahOS")
        #expect(state.goals.progressNote == "NoahOS/Tasks/Goals.md")
        state.movedFolder(from: "Planner", to: "Plans")
        #expect(state.goals.plannerFolder == "Plans")
        let decoded = try JSONDecoder().decode(VaultState.self, from: Data(#"{"goals": {"plannerFolder": 3}}"#.utf8))
        #expect(decoded.goals == GoalsSettings())   // what cannot be read is the default
    }
}

@Suite struct GreetingTests {
    private func text(hour: Int, minute: Int = 0) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: hour, minute: minute))!
        return Greeting.text(at: date, calendar: calendar)
    }

    @Test func followsTheTimeOfDay() {
        #expect(text(hour: 5) == "Good morning, Noah")
        #expect(text(hour: 11, minute: 59) == "Good morning, Noah")
        #expect(text(hour: 12) == "Good afternoon, Noah")
        #expect(text(hour: 17, minute: 59) == "Good afternoon, Noah")
        #expect(text(hour: 18) == "Good evening, Noah")
        #expect(text(hour: 23) == "Good evening, Noah")
        #expect(text(hour: 2) == "Good evening, Noah")
    }
}
