import Foundation
import Testing
@testable import NoahOSCore

@Suite struct GreetingTests {
    private func text(atHour hour: Int) -> String {
        var parts = DateComponents(year: 2026, month: 12, day: 27, hour: hour)
        parts.calendar = Calendar(identifier: .gregorian)
        return Greeting.text(at: parts.calendar!.date(from: parts)!, calendar: parts.calendar!)
    }

    @Test func theDateIsTheWeekdayAndTheMonthInFull() {
        var parts = DateComponents(year: 2026, month: 12, day: 27, hour: 15)
        parts.calendar = Calendar(identifier: .gregorian)
        #expect(Greeting.dateText(at: parts.calendar!.date(from: parts)!, calendar: parts.calendar!, locale: Locale(identifier: "en_US")) == "Sunday, December 27")
    }

    @Test func theCalendarSymbolShowsTheDayOfTheMonth() {
        var parts = DateComponents(year: 2026, month: 12, day: 28, hour: 9)
        parts.calendar = Calendar(identifier: .gregorian)
        #expect(Greeting.calendarSymbol(at: parts.calendar!.date(from: parts)!, calendar: parts.calendar!) == "28.calendar")
        parts.day = 3
        #expect(Greeting.calendarSymbol(at: parts.calendar!.date(from: parts)!, calendar: parts.calendar!) == "3.calendar")
    }

    @Test func theGreetingFollowsTheTimeOfDay() {
        #expect(text(atHour: 5) == "Good morning, \(Greeting.name)" && text(atHour: 11) == "Good morning, \(Greeting.name)")
        #expect(text(atHour: 12) == "Good afternoon, \(Greeting.name)" && text(atHour: 17) == "Good afternoon, \(Greeting.name)")
        #expect(text(atHour: 18) == "Good evening, \(Greeting.name)" && text(atHour: 23) == "Good evening, \(Greeting.name)" && text(atHour: 2) == "Good evening, \(Greeting.name)")
    }
}
