import Testing
import Foundation
@testable import NoahOSCore

@Suite struct TimelineTests {
    private func day(_ key: String) -> CalendarDay { CalendarDay(key: key)! }
    private func picture(_ path: String, _ key: String) -> TimelinePicture { TimelinePicture(path: path, notePath: "Planner/\(key).md", day: day(key)) }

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
        var state = VaultState()
        state.timeline.birthday = "1990-05-05"
        let again = try JSONDecoder().decode(VaultState.self, from: JSONEncoder().encode(state))
        #expect(again.timeline == state.timeline)
        let older = try JSONDecoder().decode(VaultState.self, from: Data("{}".utf8))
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

    @Test func eachDayIsAStopAndADayWithMoreThanFitsHasMoreThanOne() {
        let many = (1...25).map { picture("a\($0).png", "2026-03-04") }
        let bands = TimelineBands.make(from: [picture("z.png", "2026-12-01")] + many + [picture("old.png", "2025-07-07")])
        #expect(bands.map(\.day.key) == ["2025-07-07", "2026-03-04", "2026-03-04", "2026-12-01"])      // the earliest first
        #expect(bands.map(\.index) == [0, 1, 2, 3] && bands[1].pictures.count == 20 && bands[2].pictures.count == 5)
        #expect(bands[1].pictures.first?.path == "a1.png" && bands[2].pictures.first?.path == "a21.png")      // in the order the notes have them
        #expect(TimelineBands.make(from: []).isEmpty)
    }

    @Test func theYearsAreListedLatestFirstAndEachHasItsFirstStop() {
        let bands = TimelineBands.make(from: [picture("a.png", "2024-01-01"), picture("b.png", "2026-02-02"), picture("c.png", "2026-09-09"), picture("d.png", "2024-12-12")])
        #expect(TimelineBands.years(of: bands) == [2026, 2024])
        #expect(TimelineBands.firstIndex(ofYear: 2024, in: bands) == 0 && TimelineBands.firstIndex(ofYear: 2026, in: bands) == 2)
        #expect(TimelineBands.firstIndex(ofYear: 2025, in: bands) == nil)
    }

    @Test func aDayGoesToTheNearestStopAndTheEarlierOfTwoAsNear() {
        let bands = TimelineBands.make(from: [picture("a.png", "2026-01-10"), picture("b.png", "2026-01-20"), picture("c.png", "2026-03-01")])
        #expect(TimelineBands.nearestIndex(to: day("2026-01-11"), in: bands) == 0)
        #expect(TimelineBands.nearestIndex(to: day("2026-01-15"), in: bands) == 0)      // five days from each
        #expect(TimelineBands.nearestIndex(to: day("2026-02-20"), in: bands) == 2)
        #expect(TimelineBands.nearestIndex(to: day("2030-01-01"), in: bands) == 2 && TimelineBands.nearestIndex(to: day("2020-01-01"), in: bands) == 0)
        #expect(TimelineBands.nearestIndex(to: day("2026-01-01"), in: []) == nil)
    }

    @Test func aStretchHasTwentyPlacesAroundTheTunnel() {
        let slots = TimelineSlots.all
        #expect(slots.count == 20 && TimelineBands.capacity == 20 && Set(slots.map(\.id)).count == 20)
        #expect(slots.filter { $0.id.hasPrefix("floor") }.allSatisfy { $0.y == -8 && $0.rotationX == -.pi / 2 })
        #expect(slots.filter { $0.id.hasPrefix("left") }.allSatisfy { $0.x == -12 && $0.rotationY == .pi / 2 })
        #expect(slots.allSatisfy { $0.z == -3 && $0.maxWidth >= 1 && $0.maxHeight >= 1 })
    }

    @Test func thePlacesAreShuffledAsThePluginShuffledThem() {
        var random = SeededRandom(seed: "2026-12-20:2026:3")
        let first = [random.next(), random.next(), random.next()]
        for (got, want) in zip(first, [0.78656633826904, 0.8083576341159642, 0.8304824675433338]) { #expect(abs(got - want) < 1e-12) }
        let band = TimelineBand(index: 3, day: day("2026-12-20"), pictures: [])
        #expect(TimelineSlots.shuffled(for: band).map(\.id).joined(separator: ",")
                == "left-0,floor-2,left-2,ceiling-2,floor-0,ceiling-4,floor-4,left-3,floor-1,floor-3,ceiling-5,ceiling-0,ceiling-3,right-2,right-0,floor-5,ceiling-1,left-1,right-3,right-1")
        #expect(TimelineSlots.shuffled(for: band) == TimelineSlots.shuffled(for: band))      // the same each time
        #expect(Set(TimelineSlots.shuffled(for: band).map(\.id)) == Set(TimelineSlots.all.map(\.id)))
        #expect(TimelineSlots.shuffled(for: TimelineBand(index: 4, day: day("2026-12-21"), pictures: [])) != TimelineSlots.shuffled(for: band))
    }

    @Test func thePicturesAreThoseOfTheDailyNotesInThePlannerFolderEachOncePerNote() {
        let v = ScratchVault()
        v.write("Planner/2026/2026-12-20.md", "# Day\n![[a.png]] ![](../../_attachments/b.jpg) ![[a.png]] ![[Other Note]] ![[c.pdf]] ![web](https://e.com/w.png) ![[missing.png]]")
        v.write("Planner/2025/2025-01-02.md", "![[a.png]]")
        v.write("Planner/2026/Plan.md", "![[a.png]]")          // not a day
        v.write("Planner/2026/2026-02-30.md", "![[a.png]]")     // not a day on the calendar
        v.write("Elsewhere/2026-12-19.md", "![[a.png]]")        // not in the planner folder
        v.write("_attachments/a.png"); v.write("_attachments/b.jpg"); v.write("_attachments/c.pdf")
        let index = VaultIndexer.build(root: v.root)
        let pictures = TimelinePictures.collect(in: index, root: v.root, planner: "Planner")
        #expect(Set(pictures.map { "\($0.notePath) \($0.path)" }) == ["Planner/2026/2026-12-20.md _attachments/a.png", "Planner/2026/2026-12-20.md _attachments/b.jpg", "Planner/2025/2025-01-02.md _attachments/a.png"])
        #expect(pictures.filter { $0.notePath == "Planner/2026/2026-12-20.md" }.map(\.path) == ["_attachments/a.png", "_attachments/b.jpg"])      // in the note's order
        #expect(pictures.first { $0.notePath.hasSuffix("2025-01-02.md") }?.day == day("2025-01-02"))
    }
}
