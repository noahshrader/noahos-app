import Testing
import Foundation
@testable import NoahOSCore

@Suite struct ReminderScheduleTests {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    static let locale = Locale(identifier: "en_US")

    static func day(_ y: Int, _ m: Int, _ d: Int) -> CalendarDay { CalendarDay(year: y, month: m, day: d) }

    static func reminder(_ id: String, _ due: CalendarDay, at time: TimeOfDay? = nil, done: Bool = false, priority: Int = 0, repeating: Bool = false, title: String? = nil) -> Reminder {
        Reminder(id: id, title: title ?? id, notes: "", list: nil, due: ReminderDue(day: due, time: time), isCompleted: done, priority: priority, repeatRule: repeating ? ReminderRepeat(frequency: .weekly) : nil)
    }

    static func sections(_ reminders: [Reminder], today: CalendarDay) -> [ReminderSection] {
        ReminderSchedule.sections(for: reminders, today: today, calendar: calendar, locale: locale)
    }

    // MARK: Days

    @Test func dayArithmeticCrossesMonthsAndYears() {
        let c = Self.calendar
        #expect(Self.day(2026, 12, 31).adding(days: 1, in: c) == Self.day(2027, 1, 1))
        #expect(Self.day(2028, 2, 28).adding(days: 1, in: c) == Self.day(2028, 2, 29))
        #expect(Self.day(2026, 12, 17).endOfMonth(in: c) == Self.day(2026, 12, 31))
        #expect(Self.day(2027, 2, 3).endOfMonth(in: c) == Self.day(2027, 2, 28))
        #expect(Self.day(2026, 12, 17).adding(months: 2, in: c) == Self.day(2027, 2, 1))
        #expect(Self.day(2026, 12, 17).key == "2026-12-17")
    }

    // MARK: Layout

    @Test func theWeekIsTodayTomorrowAndFiveNamedDays() {
        // Thursday, 17 December 2026
        let s = Self.sections([], today: Self.day(2026, 12, 17))
        #expect(s.prefix(8).map(\.title) == ["Past Due", "Today", "Tomorrow", "Saturday", "Sunday", "Monday", "Tuesday", "Wednesday"])
        #expect(s[1].dateLabel == "Dec 17" && s[2].dateLabel == "Dec 18")      // no year: the Tasks title has it
        #expect(s[1].id == "today-2026-12-17" && s[3].id == "day-2026-12-19")
        #expect(s[1].defaultDay == Self.day(2026, 12, 17) && s[4].defaultDay == Self.day(2026, 12, 20))
    }

    @Test func monthsRunFromTheRestOfThisOneForAYear() {
        // The week ends on the 23rd: December has days left over, so it has its own section, and a year of months follows.
        let s = Self.sections([], today: Self.day(2026, 12, 17)).filter { $0.kind == .month }
        #expect(s.count == ReminderSchedule.monthCount)
        #expect(s.first?.title == "December 2026" && s.last?.title == "December 2027")
        #expect(s.first?.defaultDay == Self.day(2026, 12, 31))
    }

    @Test func aWeekThatReachesTheMonthsEndLeavesThatMonthOut() {
        // 28 December: the week runs to 3 January, taking the rest of December with it.
        let s = Self.sections([], today: Self.day(2026, 12, 28)).filter { $0.kind == .month }
        #expect(s.count == ReminderSchedule.monthCount)
        #expect(s.first?.title == "January 2027" && s.last?.title == "January 2028")
        // On the last day of the month the same holds.
        #expect(Self.sections([], today: Self.day(2026, 12, 31)).first { $0.kind == .month }?.title == "January 2027")
    }

    @Test func aReminderLandsInTheSectionOfItsDay() {
        let today = Self.day(2026, 12, 17)
        let items = [
            Self.reminder("today", today), Self.reminder("tomorrow", Self.day(2026, 12, 18)), Self.reminder("sat", Self.day(2026, 12, 19)),
            Self.reminder("late-dec", Self.day(2026, 12, 29)), Self.reminder("feb", Self.day(2027, 2, 9)), Self.reminder("next-dec", Self.day(2027, 12, 31)),
        ]
        func ids(_ id: String) -> [String] { Self.sections(items, today: today).first { $0.id == id }?.reminders.map(\.id) ?? ["<no section>"] }
        #expect(ids("today-2026-12-17") == ["today"] && ids("tomorrow-2026-12-18") == ["tomorrow"] && ids("day-2026-12-19") == ["sat"])
        #expect(ids("month-2026-12") == ["late-dec"] && ids("month-2027-02") == ["feb"] && ids("month-2027-12") == ["next-dec"])
    }

    @Test func aDayOfTheWeekNeverAlsoShowsInItsMonth() {
        let today = Self.day(2026, 12, 17)
        let s = Self.sections([Self.reminder("a", Self.day(2026, 12, 20))], today: today)
        #expect(s.flatMap(\.reminders).count == 1)
    }

    @Test func thingsPastTheLastMonthGoUnderLaterRatherThanVanish() {
        let today = Self.day(2026, 12, 17)
        let s = Self.sections([Self.reminder("far", Self.day(2029, 5, 1))], today: today)
        #expect(s.last?.kind == .later && s.last?.reminders.map(\.id) == ["far"] && s.last?.defaultDay == nil && s.last?.acceptsDrops == false)
        #expect(Self.sections([], today: today).contains { $0.kind == .later } == false)
    }

    // MARK: Past due

    @Test func lateRemindersGatherUnderPastDueAndItIsHiddenWhenEmpty() {
        let today = Self.day(2026, 12, 17)
        let s = Self.sections([Self.reminder("old", Self.day(2026, 11, 2)), Self.reminder("yesterday", Self.day(2026, 12, 16))], today: today)
        #expect(s[0].kind == .pastDue && Set(s[0].reminders.map(\.id)) == ["old", "yesterday"])
        #expect(s[0].defaultDay == today && !s[0].acceptsDrops)
        #expect(s.flatMap(\.reminders).count == 2)   // not repeated in November's or December's section
        #expect(ReminderSchedule.displayed(s).first?.kind == .pastDue)
        #expect(ReminderSchedule.displayed(Self.sections([], today: today)).first?.kind == .today)
    }

    @Test func openLateRemindersMoveToTodayKeepingTheirTime() {
        let today = Self.day(2026, 12, 17)
        let nine = TimeOfDay(hour: 9, minute: 30)
        let moves = ReminderSchedule.pastDueMoves([
            Self.reminder("allday", Self.day(2026, 12, 1)),
            Self.reminder("timed", Self.day(2026, 12, 16), at: nine),
            Self.reminder("done", Self.day(2026, 12, 1), done: true),
            Self.reminder("repeats", Self.day(2026, 12, 1), repeating: true),
            Self.reminder("today", today),
            Self.reminder("later", Self.day(2026, 12, 18)),
        ], today: today)
        #expect(moves.map(\.reminder.id) == ["allday", "timed"])
        #expect(moves[0].due == ReminderDue(day: today, time: nil))
        #expect(moves[1].due == ReminderDue(day: today, time: nine))
    }

    // MARK: Completed

    @Test func completedRemindersShowFromTodayOnly() {
        let today = Self.day(2026, 12, 17)
        let shown = ReminderSchedule.visible([
            Self.reminder("done-yesterday", Self.day(2026, 12, 16), done: true),
            Self.reminder("done-today", today, done: true),
            Self.reminder("done-next-week", Self.day(2026, 12, 24), done: true),
            Self.reminder("open-late", Self.day(2026, 12, 1)),
            Self.reminder("open", today),
        ], today: today)
        #expect(shown.map(\.id) == ["done-today", "done-next-week", "open-late", "open"])
    }

    // MARK: Order

    @Test func ordersOpenBeforeDoneThenTimedThenPriorityThenTitle() {
        let d = Self.day(2026, 12, 17)
        let sorted = ReminderSchedule.sorted([
            Self.reminder("b-plain", d, title: "B"),
            Self.reminder("done", d, at: TimeOfDay(hour: 8, minute: 0), done: true),
            Self.reminder("a-plain", d, title: "A"),
            Self.reminder("low", d, priority: 9, title: "Z"),
            Self.reminder("high", d, priority: 1, title: "Y"),
            Self.reminder("late-time", d, at: TimeOfDay(hour: 15, minute: 0)),
            Self.reminder("early-time", d, at: TimeOfDay(hour: 9, minute: 0)),
        ])
        #expect(sorted.map(\.id) == ["early-time", "late-time", "high", "low", "a-plain", "b-plain", "done"])
    }

    // MARK: Destinations

    static func destinations(today: CalendarDay) -> [ReminderDestination] {
        ReminderSchedule.destinations(today: today, calendar: calendar, locale: locale)
    }

    @Test func destinationsAreTheWeekAndTheMonthsAheadAndMatchTheViewsSections() {
        let today = Self.day(2026, 12, 17)      // a Thursday: the week ends on the 23rd, so December still has its own entry
        let all = Self.destinations(today: today)
        #expect(all.count == ReminderSchedule.weekLength + ReminderSchedule.monthCount)
        #expect(all.prefix(3).map(\.title) == ["Today", "Tomorrow", "Saturday"])
        #expect(all[ReminderSchedule.weekLength].title == "December 2026" && all[ReminderSchedule.weekLength].day == Self.day(2026, 12, 31))
        #expect(all.last?.title == "December 2027")
        // the sections are these, in this order, with the same ids and days (and Past Due before, Later after)
        let sections = Self.sections([], today: today)
        #expect(sections.dropFirst().map(\.id) == all.map(\.id) && sections.dropFirst().map(\.defaultDay) == all.map(\.day))
    }

    @Test func aWeekThatEndsAMonthLeavesThatMonthOut() {
        let all = Self.destinations(today: Self.day(2026, 12, 28))      // the week reaches the 3rd of January
        #expect(all[ReminderSchedule.weekLength].title == "January 2027")
        let endOfWeekMonth = Self.destinations(today: Self.day(2026, 12, 25))      // the week ends on the 31st: its days cover December
        #expect(endOfWeekMonth[ReminderSchedule.weekLength].title == "January 2027")
    }

    @Test func theDateChoiceIsADestinationOrCustom() {
        let all = Self.destinations(today: Self.day(2026, 12, 17))
        var date = Self.day(2026, 12, 18).date()
        var choice = ReminderDateChoice()
        #expect(choice.selection(for: date, among: all) == all[1].id && !choice.isCustom(date, among: all))
        choice.select(ReminderDateChoice.customID, date: &date, among: all)      // Custom on a day that is a destination stays Custom, on that day
        #expect(choice.selection(for: date, among: all) == ReminderDateChoice.customID && choice.isCustom(date, among: all))
        #expect(CalendarDay(date) == all[1].day)
        choice.revertCustom()      // a calendar that is cancelled
        #expect(!choice.isCustom(date, among: all))
        choice.chooseCustom()
        choice.select(all[0].id, date: &date, among: all)
        #expect(CalendarDay(date) == all[0].day && !choice.isCustom(date, among: all))
        date = Self.day(2026, 12, 29).date()      // a day that is on no destination is Custom
        #expect(ReminderDestination.matching(CalendarDay(date), in: all) == nil)
        #expect(ReminderDateChoice().isCustom(date, among: all))
    }

    @Test func aDayIsMatchedByItsDayOrByTheMonthItEnds() {
        let all = Self.destinations(today: Self.day(2026, 12, 17))
        #expect(ReminderDestination.matching(Self.day(2026, 12, 18), in: all)?.title == "Tomorrow")
        #expect(ReminderDestination.matching(Self.day(2026, 12, 31), in: all)?.title == "December 2026")
        #expect(ReminderDestination.matching(Self.day(2026, 12, 29), in: all) == nil)      // some other day of the month: a date of its own
    }
}

@Suite struct ReminderOrderTests {
    static func r(_ id: String, done: Bool = false) -> Reminder { ReminderScheduleTests.reminder(id, ReminderScheduleTests.day(2026, 12, 17), done: done) }

    @Test func aChosenOrderComesFirstAndTheRestKeepTheirPlace() {
        let list = [Self.r("a"), Self.r("b"), Self.r("c"), Self.r("d")]
        #expect(ReminderSchedule.ordered(list, by: ["c", "a"]).map(\.id) == ["c", "a", "b", "d"])
        #expect(ReminderSchedule.ordered(list, by: nil).map(\.id) == ["a", "b", "c", "d"])
        #expect(ReminderSchedule.ordered(list, by: ["gone", "b", "b"]).map(\.id) == ["b", "a", "c", "d"])
    }

    @Test func doneRemindersStayBelowOpenOnes() {
        let list = [Self.r("a"), Self.r("b", done: true), Self.r("c")]
        #expect(ReminderSchedule.ordered(list, by: ["b", "c", "a"]).map(\.id) == ["c", "a", "b"])
    }
}
