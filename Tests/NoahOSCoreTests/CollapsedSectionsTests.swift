import Testing
import Foundation
@testable import NoahOSCore

@Suite struct CollapsedSectionsTests {
    private func section(_ kind: ReminderSection.Kind, _ id: String) -> ReminderSection {
        ReminderSection(kind: kind, id: id, title: id, dateLabel: nil, defaultDay: nil, reminders: [])
    }

    @Test func todayKeepsItsStateFromOneDayToTheNext() {
        var collapsed = CollapsedSections()
        collapsed.toggle(section(.today, "today-2026-12-17"), among: [section(.today, "today-2026-12-17")])
        #expect(collapsed.isCollapsed(section(.today, "today-2026-12-18")))      // the next day's Today is the same heading
        #expect(!collapsed.isCollapsed(section(.tomorrow, "tomorrow-2026-12-18")))
    }

    @Test func aWeekdayAndAMonthAreNamedByTheirDate() {
        var collapsed = CollapsedSections()
        let sunday = section(.day, "day-2026-12-20"), december = section(.month, "month-2026-12")
        collapsed.toggle(sunday, among: [sunday, december])
        #expect(collapsed.isCollapsed(sunday) && !collapsed.isCollapsed(december) && !collapsed.isCollapsed(section(.day, "day-2026-12-27")))
    }

    @Test func aSecondToggleOpensItAgain() {
        var collapsed = CollapsedSections()
        let later = section(.later, "later")
        collapsed.toggle(later, among: [later]); collapsed.toggle(later, among: [later])
        #expect(collapsed.keys.isEmpty)
    }

    @Test func aHeadingThatIsGoneFromTheViewIsForgotten() {
        var collapsed = CollapsedSections()
        let gone = section(.day, "day-2026-12-19"), shown = section(.month, "month-2027-01")
        collapsed.toggle(gone, among: [gone, shown])
        collapsed.toggle(shown, among: [shown])      // the next change is made when the first day has left the view
        #expect(collapsed.keys == ["month-2027-01"])
    }

    @Test func expandOpensOnlyThatHeading() {
        var collapsed = CollapsedSections(keys: ["today", "later"])
        collapsed.expand(section(.today, "today-2026-12-18"))
        #expect(collapsed.keys == ["later"])
    }

    @Test func itIsKeptBetweenLaunches() throws {
        let suite = "collapsed-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(CollapsedSections.load(from: defaults).keys.isEmpty)
        CollapsedSections(keys: ["today", "month-2026-12"]).save(to: defaults)
        #expect(CollapsedSections.load(from: defaults).keys == ["today", "month-2026-12"])
    }

    @Test func aNoteGroupIsNamedByItsPlaceAndItsName() {
        var collapsed = CollapsedSections(.notes)
        let pinned = CollapsedSections.key(place: .folder("Resources"), heading: "Pinned")
        collapsed.toggle(key: pinned)
        #expect(collapsed.isCollapsed(key: pinned))
        #expect(!collapsed.isCollapsed(key: CollapsedSections.key(place: .folder("Areas"), heading: "Pinned")))      // another folder's
        #expect(!collapsed.isCollapsed(key: CollapsedSections.key(place: .folder("Resources"), heading: "Notes")))
        #expect(!collapsed.isCollapsed(key: CollapsedSections.key(place: .tag("Resources"), heading: "Pinned")))      // a tag is not a folder
        collapsed.toggle(key: pinned)
        #expect(collapsed.keys.isEmpty)
    }

    @Test func hiddenFoldersAreKeptApartFromARolledUpHeading() {
        var rolledUp = CollapsedSections(.notes)
        var hidden = CollapsedSections(.hiddenFolders)
        hidden.toggle(key: ChildFolders.key(in: .folder("Resources")))
        #expect(hidden.isCollapsed(key: ChildFolders.key(in: .folder("Resources"))))
        #expect(!rolledUp.isCollapsed(key: ChildFolders.key(in: .folder("Resources"))))      // hiding the folders does not roll the heading up
        rolledUp.toggle(key: ChildFolders.key(in: .folder("Areas")))
        #expect(!hidden.isCollapsed(key: ChildFolders.key(in: .folder("Areas"))))
        #expect(CollapsedSections.Store.hiddenFolders != .notes)
        #expect(ChildFolders.toggleTitle(hidden: false) == "Hide Folders" && ChildFolders.toggleTitle(hidden: true) == "Show Folders")
    }

    @Test func aListWithNoSectionsGetsANotesHeadingUnderAnotherSection() {
        let plain = [NoteGroup(title: "", notes: [])]
        #expect(plain.underSections().map(\.title) == ["Notes"])
        let sectioned = [NoteGroup(title: "Pinned", notes: []), NoteGroup(title: "Notes", notes: [])]
        #expect(sectioned.underSections().map(\.title) == ["Pinned", "Notes"])
    }

    @Test func aFoldersHeadingIsRolledUpInTheFolderItWasRolledUpIn() {
        var collapsed = CollapsedSections(.notes)
        collapsed.toggle(key: ChildFolders.key(in: .folder("Resources")))
        #expect(collapsed.isCollapsed(key: ChildFolders.key(in: .folder("Resources"))))
        #expect(!collapsed.isCollapsed(key: ChildFolders.key(in: .folder("Areas"))))      // another folder's stays open
        #expect(!collapsed.isCollapsed(key: ChildFolders.key(in: .folder("Resources/Notes"))))      // and so does a folder in it
        #expect(!collapsed.isCollapsed(key: CollapsedSections.key(place: .folder("Resources"), heading: "Pinned")))      // as do its note groups
    }

    @Test func theListsKeepTheirHeadingsApart() throws {
        let suite = "collapsed-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        CollapsedSections(.notes, keys: ["folder:A\nPinned"]).save(to: defaults)
        #expect(CollapsedSections.load(.notes, from: defaults).keys == ["folder:A\nPinned"])
        #expect(CollapsedSections.load(from: defaults).keys.isEmpty)      // Tasks has its own
    }

    @Test func aSectionOfATopicIsKeptByItsPageAndName() {
        var feed = CollapsedSections(.feed)
        feed.toggle(key: CollapsedSections.key(page: "Design", heading: "Habits"))
        #expect(feed.isCollapsed(key: CollapsedSections.key(page: "Design", heading: "Habits")))
        #expect(!feed.isCollapsed(key: CollapsedSections.key(page: "Tools", heading: "Habits")))       // the same name under another topic is its own
        #expect(CollapsedSections.Store.feed != .notes)      // each page keeps its own, so one never undoes the other
    }
}
