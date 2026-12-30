import Testing
import Foundation
@testable import NoahOSCore

@Suite struct TimelineTests {
    private func day(_ key: String) -> CalendarDay { CalendarDay(key: key)! }

    @Test func aDayIsReadFromItsKeyAndOnlyIfItIsOnTheCalendar() {
        #expect(CalendarDay(key: "2026-12-20") == CalendarDay(year: 2026, month: 12, day: 20))
        #expect(CalendarDay(key: " 2024-02-29 ") != nil && CalendarDay(key: "2026-02-29") == nil)
        #expect(CalendarDay(key: "2026-02-30") == nil && CalendarDay(key: "2026-13-01") == nil)
        #expect(CalendarDay(key: "2026-1-1") == nil && CalendarDay(key: "26-12-20") == nil && CalendarDay(key: "Notes") == nil && CalendarDay(key: "") == nil)
    }

    @Test func theSettingsKeepWhatIsKnownAndFixWhatIsOfNoUse() throws {
        #expect(TimelineSettings().birthday == nil && TimelineSettings().endingAge == 80 && TimelineSettings().birthDay == nil)
        let set = try JSONDecoder().decode(TimelineSettings.self, from: Data(#"{"birthday":"1990-05-05","endingAge":90}"#.utf8))
        #expect(set.birthDay == day("1990-05-05") && set.endingAge == 90)
        let odd = try JSONDecoder().decode(TimelineSettings.self, from: Data(#"{"birthday":"someday","endingAge":0}"#.utf8))
        #expect(odd.birthDay == nil && odd.endingAge == 80)
        var state = WorkspaceState()
        state.timeline.birthday = "1990-05-05"
        let again = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(again.timeline == state.timeline)
        let older = try JSONDecoder().decode(WorkspaceState.self, from: Data("{}".utf8))
        #expect(older.timeline == TimelineSettings())      // an older file has none
    }

    @Test func theLifeIsInStretchesOfAboutFiveYearsThatTheDayIsThroughInTurn() {
        let markers = TimelineLife.markers(birthday: day("1990-05-05"), endingAge: 80, on: day("2026-12-20"))
        #expect(markers.count == 16 && markers.first?.label == "1990-1995" && markers.last?.label == "2065-2070")
        #expect(markers[..<7].allSatisfy { $0.isComplete })         // everything up to May 2025 is behind
        #expect(markers[7].isCurrent && (0.32...0.33).contains(markers[7].progress))      // 2025-05-05 to 2030-05-05
        #expect(markers[8...].allSatisfy { $0.progress == 0 && !$0.isCurrent })
        #expect(TimelineLife.markers(birthday: day("1990-05-05"), endingAge: 82, on: day("2026-12-20")).count == 16)      // 82 / 5 rounds to 16, each a little longer
        #expect(TimelineLife.markers(birthday: day("1990-05-05"), endingAge: 3, on: day("1990-05-05")).count == 1)      // never fewer than one
    }

    @Test func theSettingsGiveTheirOwnDots() {
        var settings = TimelineSettings()
        #expect(settings.markers(on: day("2026-12-20")).isEmpty)      // no birthday, no dots
        settings.birthday = "1990-05-05"
        #expect(settings.markers(on: day("2026-12-20")) == TimelineLife.markers(birthday: day("1990-05-05"), endingAge: 80, on: day("2026-12-20")))
        settings.endingAge = 40
        #expect(settings.markers(on: day("2026-12-20")).count == 8)
    }

    @Test func thereAreNoDotsWithoutABirthdayOrAnAge() {
        #expect(TimelineLife.markers(birthday: nil, endingAge: 80, on: day("2026-12-20")).isEmpty)
        #expect(TimelineLife.markers(birthday: day("1990-05-05"), endingAge: 0, on: day("2026-12-20")).isEmpty)
        // a day before the birthday has nothing behind it
        #expect(TimelineLife.markers(birthday: day("1990-05-05"), endingAge: 80, on: day("1980-01-01")).allSatisfy { $0.progress == 0 })
    }

    @Test func aLeapDayIsTheTwentyEighthInAYearWithoutOne() {
        let markers = TimelineLife.markers(birthday: day("2000-02-29"), endingAge: 5, on: day("2001-02-28"))
        #expect(markers.count == 1 && markers[0].startYear == 2000 && markers[0].endYear == 2005 && (0.19...0.21).contains(markers[0].progress))
    }
}
