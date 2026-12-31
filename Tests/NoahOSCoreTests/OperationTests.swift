import Testing
import Foundation
@testable import NoahOSCore

@Suite struct NameTests {
    @Test func validNames() throws {
        #expect(try WorkspaceOperations.validName("  Plan 2026 ") == "Plan 2026")
        #expect(try WorkspaceOperations.validName("Café ☕") == "Café ☕")
        for bad in ["", "   ", "a/b", "a:b", ".hidden", String(repeating: "x", count: 300)] {
            #expect(throws: OperationError.self) { try WorkspaceOperations.validName(bad) }
        }
    }

    @Test func aTypedExtensionIsNotDoubled() throws {
        #expect(try WorkspaceOperations.validNoteName("Plan.md") == "Plan")
        #expect(try WorkspaceOperations.validNoteName("Plan.MD ") == "Plan")
        #expect(try WorkspaceOperations.validNoteName("v1.2") == "v1.2")
        #expect(throws: OperationError.self) { try WorkspaceOperations.validNoteName(".md") }
    }
}

@Suite struct CreateTests {
    @Test func newNotesNeverOverwrite() throws {
        let v = ScratchWorkspace()
        v.write("Sub/Untitled.md", "mine")
        #expect(try WorkspaceOperations.createNote(titled: "Untitled", inFolder: "Sub", root: v.root) == "Sub/Untitled 2.md")
        #expect(try WorkspaceOperations.createNote(titled: "Untitled", inFolder: "Sub", root: v.root) == "Sub/Untitled 3.md")
        #expect(v.read("Sub/Untitled.md") == "mine")
        #expect(try WorkspaceOperations.createNote(titled: "Top", inFolder: "", root: v.root, contents: Data("hi".utf8)) == "Top.md")
        #expect(v.read("Top.md") == "hi")
    }

    @Test func aNoteNeverWrittenInIsDeletedForGoodAndOneWithSomethingInItIsLeft() throws {
        let v = ScratchWorkspace()
        v.write("Sub/Untitled.md", "")
        v.write("Sub/Kept.md", "x")
        try WorkspaceOperations.discardEmpty("Sub/Untitled.md", root: v.root)
        try WorkspaceOperations.discardEmpty("Sub/Kept.md", root: v.root)
        #expect(!v.exists("Sub/Untitled.md") && v.read("Sub/Kept.md") == "x")
        try WorkspaceOperations.discardEmpty("Sub/Gone.md", root: v.root)      // not there: nothing to delete
    }

    @Test func anExactNameIsAnErrorNotASuffix() throws {
        let v = ScratchWorkspace()
        #expect(try WorkspaceOperations.createNote(titled: "Today", inFolder: "J", root: v.root, uniquely: false) == "J/Today.md")
        #expect(throws: OperationError.alreadyExists("Today")) { try WorkspaceOperations.createNote(titled: "Today", inFolder: "J", root: v.root, uniquely: false) }
        #expect(!v.exists("J/Today 2.md"))
    }

    @Test func foldersAndInvalidNames() throws {
        let v = ScratchWorkspace()
        #expect(try WorkspaceOperations.createFolder(named: "Ideas", inFolder: "", root: v.root) == "Ideas")
        #expect(try WorkspaceOperations.createFolder(named: "Deep", inFolder: "Ideas", root: v.root) == "Ideas/Deep")
        #expect(throws: OperationError.alreadyExists("Ideas")) { try WorkspaceOperations.createFolder(named: "Ideas", inFolder: "", root: v.root) }
        #expect(throws: OperationError.self) { try WorkspaceOperations.createNote(titled: "a/b", inFolder: "", root: v.root) }
    }
}

@Suite struct DailyNoteTests {
    @Test func pathIsInTheCurrentYearsFolderInThePlannerFolder() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let date = cal.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 23, minute: 30))!
        #expect(DailyNote.path(for: date, planner: "Planner", calendar: cal) == "Planner/2027/2027-01-03.md")
        #expect(DailyNote.yearFolder(for: date, planner: "Areas/Planner", calendar: cal) == "Areas/Planner/2027")
        #expect(DailyNote.path(for: date, planner: "", calendar: cal) == "2027/2027-01-03.md")          // the years at the top of the workspace
        // a planner folder cannot lead out of the workspace
        #expect(DailyNote.path(for: date, planner: "../../x", calendar: cal) == "x/2027/2027-01-03.md")
    }

    @Test func aDaysNoteIsShownWithItsDayWrittenOut() {
        let us = Locale(identifier: "en_US")
        #expect(DailyNote.displayedTitle(ofNote: "Planner/2026/2026-12-30.md", planner: "Planner", locale: us) == "December 30, 2026")
        #expect(DailyNote.displayedTitle(ofNote: "Planner/2026/2026-12-30 🚢.md", planner: "Planner", locale: us) == "December 30, 2026 🚢")      // what the person added stays
        #expect(DailyNote.displayedTitle(ofNote: "Planner/2027/2027-01-03.md", planner: "Planner", locale: us) == "January 3, 2027")
        #expect(DailyNote.displayedTitle(ofNote: "Planner/2026/Notes.md", planner: "Planner", locale: us) == nil)      // not a day's
        #expect(DailyNote.displayedTitle(ofNote: "Other/2026/2026-12-30.md", planner: "Planner", locale: us) == nil)      // not in the planner
        #expect(DailyNote.displayedTitle(ofNote: "Planner/2025/2026-12-30.md", planner: "Planner", locale: us) == nil)      // not in the day's year
    }

    @Test func aTitleTypedOverADaysNoteKeepsTheDateAsItsName() {
        let us = Locale(identifier: "en_US"), day = CalendarDay(year: 2026, month: 12, day: 30)
        #expect(DailyNote.fileTitle(forTyped: "December 30, 2026", ofDay: day, locale: us) == "2026-12-30")
        #expect(DailyNote.fileTitle(forTyped: "December 30, 2026 🚢", ofDay: day, locale: us) == "2026-12-30 🚢")
        #expect(DailyNote.fileTitle(forTyped: "2026-12-30 trip", ofDay: day, locale: us) == "2026-12-30 trip")      // the file's own name, as the lists' Rename shows it
        #expect(DailyNote.fileTitle(forTyped: "December 30, 20266", ofDay: day, locale: us) == nil)
        #expect(DailyNote.fileTitle(forTyped: "Groceries", ofDay: day, locale: us) == nil)      // the date is the note's name
    }
}

@Suite struct DefaultSortTests {
    @Test func theDefaultIsEveryFoldersSortUnlessItHasItsOwn() throws {
        var s = WorkspaceState()
        #expect(s.defaultSort == .modified && s.sort(forFolder: "A") == .modified)
        s.setSort(.created, forFolder: "Mine")
        s.defaultSort = .titleDescending
        #expect(s.sort(forFolder: "A") == .titleDescending && s.sort(forFolder: "") == .titleDescending)
        #expect(s.sort(forFolder: "Mine") == .created)                     // one the person chose stays
        let v = ScratchWorkspace()
        try WorkspaceStateFile.save(s, to: v.root)
        let loaded = try WorkspaceStateFile.load(from: v.root).state
        #expect(loaded.defaultSort == .titleDescending && loaded.sort(forFolder: "Mine") == .created)
    }

    @Test func aSortIsAFieldAndADirectionAndEveryPairIsOne() {
        var seen = Set<NoteSort>()
        for field in NoteSortField.allCases { for direction in NoteSortDirection.allCases {
            let sort = NoteSort(field, direction)
            #expect(sort.field == field && sort.direction == direction)
            seen.insert(sort)
        } }
        #expect(seen.count == 6)
        #expect(NoteSort.modified.direction == .descending && NoteSort.created.direction == .descending && NoteSort.title.direction == .ascending)   // as they were saved
    }

    @Test func choosingAnotherFieldGivesItsUsualDirectionAndTheSameKeepsTheDirection() {
        #expect(NoteSort.modifiedAscending.ordered(by: .modified) == .modifiedAscending && NoteSort.titleDescending.ordered(by: .title) == .titleDescending)
        #expect(NoteSort.modifiedAscending.ordered(by: .title) == .title && NoteSort.titleDescending.ordered(by: .created) == .created)
        #expect(NoteSort.created.running(.ascending) == .createdAscending && NoteSort.title.running(.descending) == .titleDescending)
    }

    @Test func datesRunBothWaysAndSectionsFollowThem() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func note(_ id: String, daysAgo: Double) -> NoteRecord {
            NoteRecord(id: id, title: id, folder: "", modified: now.addingTimeInterval(-daysAgo * 86400), created: now.addingTimeInterval(-(60 - daysAgo) * 86400), byteCount: 1, tags: [], contentSkipped: false)
        }
        let notes = [note("mid", daysAgo: 3), note("new", daysAgo: 0), note("old", daysAgo: 60)]
        func ids(_ sort: NoteSort) -> [String] { NoteListing.groups(notes, sort: sort, pinned: [], now: now).flatMap { $0.notes.map(\.id) } }
        #expect(ids(.modified) == ["new", "mid", "old"] && ids(.modifiedAscending) == ["old", "mid", "new"])
        #expect(ids(.created) == ["old", "mid", "new"] && ids(.createdAscending) == ["new", "mid", "old"])    // created runs the other way in this fixture
        let titles = NoteListing.groups(notes, sort: .modifiedAscending, pinned: [], now: now).map(\.title)
        #expect(titles.count == 3 && Set(titles).count == 3 && titles.last == NoteListing.groups(notes, sort: .modified, pinned: [], now: now).first?.title)
    }
}

@Suite struct DailiesTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date { Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }

    @Test func aYearFolderAtTheTopOfTheWorkspaceIsOneThatBelongsInThePlanner() {
        let folders = ["2025", "2026", "Planner", "Planner/2026", "Notes/2020", "20", "1999x", "٢٠٢٦"]
        #expect(DailyNote.strayYearFolders(among: folders, planner: "Planner") == ["2025", "2026"])
        #expect(DailyNote.strayYearFolders(among: folders, planner: "").isEmpty)       // the planner folder is the top: they are where they belong
    }

    @Test func thePlannerFolderIsShownApartWhileDailiesAreKeptAndOnlyThen() {
        var s = WorkspaceState()
        #expect(s.plannerFolder == nil)
        s.dailyNote.enabled = true
        #expect(s.plannerFolder == "Planner")
        s.movedFolder(from: "Planner", to: "Areas/Planner")
        #expect(s.plannerFolder == "Areas/Planner")        // the planner folder is the setting, and follows its folder
        s.goals.plannerFolder = "../Planner/./"
        #expect(s.plannerFolder == "Planner" && DailyNote.yearFolder(for: date(2026, 12, 19), planner: s.goals.plannerFolder) == "Planner/2026")      // it cannot lead out of the workspace
        s.goals.plannerFolder = "Journal/Daily"
        #expect(s.plannerFolder == "Journal/Daily")        // whatever folder Settings has chosen, not a folder named Planner
        s.goals.plannerFolder = ""
        #expect(s.plannerFolder == nil)        // the top of the workspace is not a folder to show
    }

    @Test func theDaysNoteIsFoundOnlyWhileDailiesAreKeptAndOnceItIsMade() {
        let day = date(2026, 12, 19)
        var index = WorkspaceIndex()
        let note = NoteRecord(id: "Journal/2026/2026-12-19.md", title: "2026-12-19", folder: "Journal/2026", modified: .distantPast, created: .distantPast, byteCount: 0, tags: [], contentSkipped: false)
        index.notes = [note]
        index.notesByID[note.id] = note
        var s = WorkspaceState()
        s.goals.plannerFolder = "Journal"
        #expect(!s.isPlanner(.folder("Journal")) && s.daysNote(in: index, on: day) == nil)      // dailies are not kept
        s.dailyNote.enabled = true
        #expect(s.isPlanner(.folder("Journal")) && !s.isPlanner(.folder("Journal/2026")) && !s.isPlanner(.allNotes) && !s.isPlanner(nil))
        #expect(s.daysNote(in: index, on: day)?.id == "Journal/2026/2026-12-19.md")
        #expect(s.daysNote(in: index, on: date(2026, 12, 20)) == nil)      // until the day's note is made
    }

    @Test func aDaysNoteIsNamedByItsDayAloneOrByItsDayAndMore() {
        #expect(DailyNote.day(ofTitle: "2026-12-16") == CalendarDay(year: 2026, month: 12, day: 16))
        #expect(DailyNote.day(ofTitle: "2026-03-15 🚢") == CalendarDay(year: 2026, month: 3, day: 15))      // a day's note the person added to the name of
        for title in ["2026-12-16x", "2026-12-1", "2026-02-30", "Notes 2026-12-16", "2026-12-16-draft", ""] { #expect(DailyNote.day(ofTitle: title) == nil, "\(title)") }
        #expect(DailyNote.day(ofNote: "Planner/2026/2026-12-16 🎄.md", planner: "Planner") == CalendarDay(year: 2026, month: 12, day: 16))
        #expect(DailyNote.day(ofNote: "Planner/2025/2026-12-16.md", planner: "Planner") == nil && DailyNote.day(ofNote: "Inbox/2026-12-16.md", planner: "Planner") == nil)      // only in its own year's folder
    }

    @Test func theDaysNoteIsTheOneNamedByTheDayOrElseOneNamedByTheDayAndMoreInItsYearsFolder() {
        let day = CalendarDay(year: 2026, month: 3, day: 15)
        let renamed = WorkspaceIndexer.listing(of: ["Planner/2026/2026-03-15 🚢.md", "Planner/2026/2026-03-16.md", "Planner/2025/2026-03-15.md", "Inbox/2026-03-15.md"].map(NoteRecord.stub))
        #expect(DailyNote.note(on: day, planner: "Planner", in: renamed)?.id == "Planner/2026/2026-03-15 🚢.md")      // the renamed one, so that no other is made for the day
        let both = WorkspaceIndexer.listing(of: ["Planner/2026/2026-03-15 🚢.md", "Planner/2026/2026-03-15.md"].map(NoteRecord.stub))
        #expect(DailyNote.note(on: day, planner: "Planner", in: both)?.id == "Planner/2026/2026-03-15.md")      // the one named by the day alone first
        #expect(DailyNote.note(on: CalendarDay(year: 2028, month: 1, day: 1), planner: "Planner", in: both) == nil)      // a day with none, in a year with no folder yet
        #expect(DailyNote.yearFolder(for: CalendarDay(year: 2028, month: 1, day: 1), planner: "Planner") == "Planner/2028")      // where one is made for it
    }

    @Test func thePlannersWeekKnowsTheDaysWithANoteAndIsInEveryFolderOfThePlanner() {
        let index = WorkspaceIndexer.listing(of: ["Planner/2026/2026-03-15 🚢.md", "Planner/2026/2026-03-16.md", "Planner/2025/2026-03-17.md", "Planner/Development Plan.md", "Inbox/2026-03-18.md"].map(NoteRecord.stub))
        #expect(DailyNote.days(withNotesIn: index, planner: "Planner") == [CalendarDay(year: 2026, month: 3, day: 15), CalendarDay(year: 2026, month: 3, day: 16)])      // in their own year's folder only
        var s = WorkspaceState()
        #expect(!s.isInPlanner(.folder("Planner")))      // not while the planner is off
        s.dailyNote.enabled = true
        #expect(s.isInPlanner(.folder("Planner")) && s.isInPlanner(.folder("Planner/2026")) && !s.isInPlanner(.folder("Planners")) && !s.isInPlanner(.folder("Inbox")) && !s.isInPlanner(.allNotes) && !s.isInPlanner(nil))
    }

    @Test func theDaysNoteIsInItsYearsFolderOnlyAndTheDaysIconIsTheCalendarPageOfTheDay() {
        var s = WorkspaceState()
        s.goals.plannerFolder = "Journal"
        s.dailyNote.enabled = true
        let today = s.dailyNotePath()
        let index = WorkspaceIndexer.listing(of: [today, "Journal/Loose.md", "Other/Loose.md"].map(NoteRecord.stub))
        let groups = NoteListing.groups(in: index, place: .folder("Journal"), state: s)
        #expect(Set(groups.flatMap(\.notes).map(\.id)) == ["Journal/Loose.md"])      // the planner folder's list has its own notes: the day's is in the year's folder, and is not pinned yet
        #expect(Set(NoteListing.groups(in: index, place: .folder("Journal/\(Calendar.current.component(.year, from: Date()))"), state: s).flatMap(\.notes).map(\.id)) == [today])
        #expect(Set(NoteListing.groups(in: index, place: .folder("Other"), state: s).flatMap(\.notes).map(\.id)) == ["Other/Loose.md"])
        let withPlan = WorkspaceIndexer.listing(of: [today, "Journal/Development Plan.md", "Journal/Loose.md"].map(NoteRecord.stub))
        let planGroups = NoteListing.groups(in: withPlan, place: .folder("Journal"), state: s)
        #expect(planGroups.flatMap(\.notes).map(\.id).contains("Journal/Development Plan.md"))      // the plan is a note of the list like the others
    }

    @Test func aPinnedDaysNoteIsPinnedInItsYearsFolderAndNotListedInThePlannerFolder() {
        var s = WorkspaceState()
        s.goals.plannerFolder = "Journal"
        s.dailyNote.enabled = true
        let today = s.dailyNotePath()
        let index = WorkspaceIndexer.listing(of: [today, "Journal/Loose.md", "Journal/2020/2020-01-01.md"].map(NoteRecord.stub))
        s.togglePin(today)      // by the person: the app pins nothing
        #expect(NoteListing.groups(in: index, place: .folder("Journal"), state: s).flatMap(\.notes).map(\.id) == ["Journal/Loose.md"])      // the planner folder: its own notes only
        let year = NoteListing.groups(in: index, place: .folder("Journal/\(Calendar.current.component(.year, from: Date()))"), state: s)
        #expect(year.map(\.title) == [NoteListing.pinnedTitle] && year[0].notes.map(\.id) == [today])      // pinned in its own year's folder
    }

    @Test func theDevelopmentPlanIsTheYearsNoteInThePlannerFolderAndIsListedLikeAnyOther() {
        let year = Calendar.current.component(.year, from: Date())
        let plan = "Journal/\(year) Development Plan.md"
        let notes = ["Journal/2026/2026-12-19.md", "Journal/scratchpad.md", "Journal/Loose.md", "Other/Scratchpad.md", plan,
                     "Journal/\(year - 1) Development Plan.md", "Journal/\(year) Daily Regimen Development Plan.md", "Other/\(year) Development Plan.md"].map(NoteRecord.stub)
        let index = WorkspaceIndexer.listing(of: notes)
        var s = WorkspaceState()
        s.goals.plannerFolder = "Journal"
        #expect(s.developmentPlan(in: index) == nil)      // dailies are not kept
        s.dailyNote.enabled = true
        #expect(s.developmentPlan(in: index)?.id == plan)      // the year's before another's, in the planner folder only, and not the daily regimen's
        func planOf(_ ids: String...) -> String? { s.developmentPlan(in: WorkspaceIndexer.listing(of: ids.map(NoteRecord.stub)))?.id }
        #expect(planOf("Journal/Development Plan.md") == "Journal/Development Plan.md")      // a plan with no year is the plan
        #expect(planOf("Journal/\(year - 1) Development Plan.md") == "Journal/\(year - 1) Development Plan.md")      // so is another year's, until there is this year's
        #expect(planOf("Journal/\(year) Daily Regimen Development Plan.md", "Other/Development Plan.md") == nil)
        s.pins = ["Journal/Development Plan.md"]
        #expect(planOf("Journal/Development Plan.md", "Journal/\(year) Development Plan.md") == "Journal/Development Plan.md")      // the pinned one, not one made after it for the year
        s.pins = []
        let groups = NoteListing.groups(in: index, place: .folder("Journal"), state: s)
        #expect(Set(groups.flatMap(\.notes).map(\.id)) == ["Journal/scratchpad.md", "Journal/Loose.md", plan, "Journal/\(year - 1) Development Plan.md", "Journal/\(year) Daily Regimen Development Plan.md"])
        #expect(groups.flatMap(\.notes).map(\.id).contains(plan))      // the plan is a note of the list like the others
        #expect(Set(NoteListing.groups(in: index, place: .folder("Other"), state: s).flatMap(\.notes).map(\.id)) == ["Other/Scratchpad.md", "Other/\(year) Development Plan.md"])
    }

    @Test func theScratchpadIsTheNoteOfThatNameAtTheTopOfTheWorkspaceInAnyCaseAndNotOneInAFolder() {
        let index = WorkspaceIndexer.listing(of: ["Journal/Scratchpad.md", "Other/Loose.md"].map(NoteRecord.stub))
        #expect(Scratchpad.note(in: index) == nil)
        let top = WorkspaceIndexer.listing(of: ["scratchpad.md", "Journal/Scratchpad.md"].map(NoteRecord.stub))
        #expect(Scratchpad.note(in: top)?.id == "scratchpad.md")
    }

    @Test func aDaysNoteIsInTheYearsFolderInTheCurrentPlannerFolder() {
        var s = WorkspaceState()
        #expect(s.dailyNotePath(on: date(2026, 12, 19)) == "Planner/2026/2026-12-19.md")
        s.movedFolder(from: "Planner", to: "Areas/Planner")      // the planner folder is the setting, and follows its folder
        #expect(s.dailyNotePath(on: date(2027, 1, 1)) == "Areas/Planner/2027/2027-01-01.md")
    }

    @Test func aFoldersChildrenAreTheFoldersDirectlyInIt() {
        let tree = WorkspaceIndexer.folderTree(counts: ["A": 3, "A/B": 2, "A/B/C": 1, "A/D": 1, "E": 1])
        #expect(tree.children(of: .folder("A")).map(\.id) == ["A/B", "A/D"])      // not the ones in B
        #expect(tree.children(of: .folder("A/B")).map(\.id) == ["A/B/C"])
        #expect(tree.children(of: .folder("E")).isEmpty && tree.children(of: .folder("Z")).isEmpty)
        #expect(tree.children(of: .allNotes).isEmpty && tree.children(of: .tag("x")).isEmpty && tree.children(of: nil).isEmpty)      // only a folder has any
    }

    @Test func aFolderCanBeTakenOutOfTheTree() {
        let tree = WorkspaceIndexer.folderTree(counts: ["Inbox": 1, "Planner": 2, "Planner/2025": 3, "Planner/2026": 4, "Planner/2026/Trips": 1, "Resources": 1])
        let (planner, others) = tree.separatingFolder("Planner")
        #expect(planner?.id == "Planner" && planner?.children?.map(\.id) == ["Planner/2025", "Planner/2026"])      // with the years in it
        #expect(others.map(\.id) == ["Inbox", "Resources"])
        let (year, rest) = tree.separatingFolder("Planner/2026")
        #expect(year?.id == "Planner/2026" && year?.children?.map(\.id) == ["Planner/2026/Trips"])
        #expect(rest.map(\.id) == ["Inbox", "Planner", "Resources"] && rest[1].children?.map(\.id) == ["Planner/2025"])
        let (next, same) = tree.separatingFolder("Planner/2027")          // a folder that is not there yet: nothing to show
        #expect(next == nil && same == tree)
        #expect(tree.separatingFolder(nil).folder == nil && tree.separatingFolder(nil).others == tree)
    }

    @Test func aDaysNotePinnedByThePersonFollowsItsYearsFolderAndItsRename() {
        var s = WorkspaceState()
        s.pins = ["Notes/Keep.md", "2026/2026-12-16.md"]
        s.movedFolder(from: "2026", to: "Planner/2026")           // the folder moved (a year folder gathered into the planner): the pin follows
        s.renamed("Planner/2026/2026-12-16.md", to: "Planner/2026/2026-12-16 🎄.md")
        #expect(s.pins == ["Notes/Keep.md", "Planner/2026/2026-12-16 🎄.md"])
    }

    @Test func theSettingsDefaultToOffAndSurviveAFileThatLacksThem() throws {
        #expect(DailyNoteSettings().enabled == false)
        let loaded = try JSONDecoder().decode(DailyNoteSettings.self, from: Data(#"{"folder":"Days","pinnedDay":"2026-12-16"}"#.utf8))      // the folder setting and the pinned day of an older file are not read
        #expect(loaded == DailyNoteSettings())
        let saved = DailyNoteSettings(template: nil, enabled: true)
        #expect(try JSONDecoder().decode(DailyNoteSettings.self, from: JSONEncoder().encode(saved)) == saved)
    }

    @Test func theTreeFindsTheFoldersInAFolder() {
        let tree = [FolderNode(id: "A", name: "A", children: [FolderNode(id: "A/B", name: "B", children: [FolderNode(id: "A/B/C", name: "C", children: nil, count: 1)], count: 1)], count: 1),
                    FolderNode(id: "Z", name: "Z", children: nil, count: 1)]
        #expect(tree.folders(in: "").map(\.name) == ["A", "Z"] && tree.folders(in: "A").map(\.name) == ["B"] && tree.folders(in: "A/B").map(\.name) == ["C"])
        #expect(tree.folders(in: "Z").isEmpty && tree.folders(in: "Nope").isEmpty && tree.paths == ["A", "A/B", "A/B/C", "Z"])
    }
}

@Suite struct StateTests {
    @Test func roundTripAndDefaults() throws {
        let v = ScratchWorkspace()
        #expect(try WorkspaceStateFile.load(from: v.root).state == WorkspaceState())
        var s = WorkspaceState()
        s.togglePin("A.md"); s.togglePin("B.md"); s.setSort(.title, forFolder: "Projects")
        try WorkspaceStateFile.save(s, to: v.root)
        let loaded = try WorkspaceStateFile.load(from: v.root)
        #expect(loaded.state == s && !loaded.recovered)
        #expect(loaded.state.sort(forFolder: "Projects") == .title && loaded.state.sort(forFolder: "Other") == .modified)
    }

    @Test func pinsFollowRenamesAndDeletes() {
        var s = WorkspaceState(); s.pins = ["A.md", "B.md"]
        s.renamed("A.md", to: "C.md"); #expect(s.pins == ["C.md", "B.md"])
        s.removed("B.md"); #expect(s.pins == ["C.md"])
        s.togglePin("C.md"); #expect(s.pins.isEmpty)
    }

    @Test func anUnreadableFileIsSetAsideNotOverwritten() throws {
        let v = ScratchWorkspace()
        v.write(".noahos/state.json", "{ not json")
        let loaded = try WorkspaceStateFile.load(from: v.root)
        #expect(loaded.recovered && loaded.state == WorkspaceState())
        #expect(!v.exists(".noahos/state.json"))
        let kept = try FileManager.default.contentsOfDirectory(atPath: v.root.appendingPathComponent(".noahos").path)
        #expect(kept.count == 1 && v.read(".noahos/" + kept[0]) == "{ not json")
    }

    @Test func missingKeysAndUnknownSortsKeepTheRest() throws {
        let v = ScratchWorkspace()
        v.write(".noahos/state.json", #"{"pins":["A.md"],"sortByFolder":{"X":"title","Y":"someday"},"dailyNote":{"enabled":true}}"#)
        let loaded = try WorkspaceStateFile.load(from: v.root)
        #expect(!loaded.recovered)
        #expect(loaded.state.pins == ["A.md"] && loaded.state.sortByFolder == ["X": .title])
        #expect(loaded.state.dailyNote.enabled && loaded.state.dailyNote.template == DailyNoteSettings().template)
    }

    @Test func aFileThatCannotBeReadIsAnErrorNotDefaults() throws {
        let v = ScratchWorkspace()
        v.write(".noahos/state.json", "{}")
        let file = WorkspaceStateFile.url(in: v.root)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(throws: (any Error).self) { try WorkspaceStateFile.load(from: v.root) }
        #expect(v.exists(".noahos/state.json"))
    }

    @Test func stateFolderIsNotIndexed() throws {
        let v = ScratchWorkspace()
        v.write("A.md", "x")
        try WorkspaceStateFile.save(WorkspaceState(), to: v.root)
        #expect(WorkspaceIndexer.build(root: v.root).notes.map(\.id) == ["A.md"])
    }
}

@Suite struct ListingTests {
    func note(_ id: String, _ days: Double) -> NoteRecord {
        let d = Date(timeIntervalSince1970: 1_800_000_000 - days * 86_400)
        return NoteRecord(id: id, title: (id as NSString).deletingPathExtension, folder: "", modified: d, created: d, byteCount: 0, tags: [], contentSkipped: false)
    }

    @Test func aNotePickerOffersTheNotesWhosePathHasEveryWord() {
        var index = WorkspaceIndex()
        index.notes = [note("Resources/Day Template.md", 1), note("Resources/Other.md", 2), note("Planner/day.md", 3)]
        #expect(index.notes(withPathContaining: "day temp").map(\.id) == ["Resources/Day Template.md"])
        #expect(index.notes(withPathContaining: "DAY").map(\.id) == ["Resources/Day Template.md", "Planner/day.md"])      // case aside, in the workspace's order
        #expect(index.notes(withPathContaining: "").count == 3 && index.notes(withPathContaining: "", limit: 2).count == 2)
        #expect(index.notes(withPathContaining: "nothing").isEmpty)
    }

    @Test func aRowShowsTheSortsDateAndForATitleSortTheModifiedOneOrInThePlannerTheCreatedOne() {
        let made = Date(timeIntervalSince1970: 1_700_000_000), edited = Date(timeIntervalSince1970: 1_800_000_000)
        let n = NoteRecord(id: "Planner/2025/2025-05-28.md", title: "2025-05-28", folder: "Planner/2025", modified: edited, created: made, byteCount: 0, tags: [], contentSkipped: false)
        #expect(NoteSort.created.shownDate(of: n, inPlanner: false) == made && NoteSort.modified.shownDate(of: n, inPlanner: false) == edited)
        #expect(NoteSort.title.shownDate(of: n, inPlanner: false) == edited)      // elsewhere a title sort shows when the note was last edited
        #expect(NoteSort.title.shownDate(of: n, inPlanner: true) == made && NoteSort.titleDescending.shownDate(of: n, inPlanner: true) == made)
        #expect(NoteSort.modified.shownDate(of: n, inPlanner: true) == edited && NoteSort.created.shownDate(of: n, inPlanner: true) == made)      // a sort by a date shows it, in the planner too
    }

    @Test func pinnedNotesComeFirstInTheSortOrderNotThePinOrder() {
        let notes = [note("a.md", 1), note("b.md", 2), note("c.md", 3)]
        let groups = NoteListing.groups(notes, sort: .modified, pinned: ["c.md", "gone.md", "a.md"], now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(groups.first?.title == "Pinned" && groups.first?.notes.map(\.id) == ["a.md", "c.md"])      // c was pinned first, a is newer
        #expect(groups.dropFirst().flatMap(\.notes).map(\.id) == ["b.md"])          // a pinned note is not repeated below
        #expect(groups.map(\.isPinnedSection) == [true, false])      // only the Pinned section is told as one (a list draws it as a card)
    }

    @Test func pinnedNotesFollowTheSortWhicheverWayItRuns() {
        let notes = [note("b.md", 3), note("c.md", 0), note("a.md", 60), note("d.md", 7), note("e.md", 30)]
        func sections(_ sort: NoteSort, pinned: [String]) -> [[String]] {
            NoteListing.groups(notes, sort: sort, pinned: pinned, now: Date(timeIntervalSince1970: 1_800_000_000)).map { $0.notes.map(\.id) }
        }
        let pinned = ["a.md", "c.md", "d.md"]        // pinned in an order that is not the order of any sort
        #expect(sections(.modified, pinned: pinned) == [["c.md", "d.md", "a.md"], ["b.md", "e.md"]])
        #expect(sections(.modifiedAscending, pinned: pinned) == [["a.md", "d.md", "c.md"], ["e.md", "b.md"]])
        #expect(sections(.created, pinned: pinned) == sections(.modified, pinned: pinned))      // the notes' created and modified dates are the same here: the same order
        #expect(sections(.createdAscending, pinned: pinned) == sections(.modifiedAscending, pinned: pinned))
        #expect(sections(.title, pinned: pinned) == [["a.md", "c.md", "d.md"], ["b.md", "e.md"]])
        #expect(sections(.titleDescending, pinned: pinned) == [["d.md", "c.md", "a.md"], ["e.md", "b.md"]])
        #expect(sections(.title, pinned: ["d.md", "a.md", "c.md"]) == sections(.title, pinned: pinned))      // the order they were pinned in does not matter
    }

    @Test func withPinsEverythingElseIsOneNotesSection() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let notes = [note("a.md", 1), note("b.md", 20), note("c.md", 3), note("d.md", 90)]
        let groups = NoteListing.groups(notes, sort: .modified, pinned: ["d.md"], now: now)
        #expect(groups.map(\.title) == ["Pinned", "Notes"])
        #expect(groups[1].notes.map(\.id) == ["a.md", "c.md", "b.md"])                 // newest first, not split by date
        #expect(NoteListing.groups(notes, sort: .title, pinned: ["a.md"], now: now).map(\.title) == ["Pinned", "Notes"])
        #expect(NoteListing.groups(notes, sort: .modified, pinned: ["a.md", "b.md", "c.md", "d.md"], now: now).map(\.title) == ["Pinned"])
        #expect(NoteListing.groups(notes, sort: .modified, pinned: [], now: now).map(\.title).contains("Notes") == false)
    }

    @Test func titleSortRunsEitherWay() throws {
        let notes = [note("b 10.md", 1), note("b 2.md", 2), note("a.md", 3)]
        let groups = NoteListing.groups(notes, sort: .titleDescending, pinned: [])
        #expect(groups.count == 1 && groups[0].title.isEmpty && groups[0].notes.map(\.id) == ["b 10.md", "b 2.md", "a.md"])
        #expect(NoteListing.groups(notes, sort: .titleDescending, pinned: ["a.md"]).map { $0.notes.map(\.id) } == [["a.md"], ["b 10.md", "b 2.md"]])
        #expect(NoteSort.titleDescending.isByTitle && NoteSort.title.isByTitle && !NoteSort.modified.isByTitle && NoteSort.titleDescending.field == .title)

        var state = WorkspaceState()
        state.setSort(.titleDescending, forFolder: "Projects")
        let loaded = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(loaded.sort(forFolder: "Projects") == .titleDescending)
    }

    @Test func titleSortHasOneSection() {
        let notes = [note("b 10.md", 1), note("b 2.md", 2), note("a.md", 3)]
        let groups = NoteListing.groups(notes, sort: .title, pinned: [])
        #expect(groups.count == 1 && groups[0].title.isEmpty && groups[0].notes.map(\.id) == ["a.md", "b 2.md", "b 10.md"])
    }
}

@Suite struct RenameTests {
    func workspace() -> (ScratchWorkspace, WorkspaceIndex) {
        let v = ScratchWorkspace()
        v.write("Old.md", "self [[Old]] and [[old#Head|me]]")
        v.write("A.md", "name [[Old]] alias [[Old|shown]] head [[Old#Part]] embed ![[Old]] path [[Old.md]] lower [[old]] end")
        v.write("Sub/B.md", "path [[Old]] and [[Sub/Other]]")
        v.write("Sub/Other.md", "[[Old]] stays pointed here: [[Other]]")
        v.write("Unrelated.md", "[[Nothing]] and [[Older]] and ```[[Old]]```\n```\n[[Old]]\n```\n")
        return (v, WorkspaceIndexer.build(root: v.root))
    }

    @Test func linksFollowTheRenameAndNothingElseChanges() throws {
        let (v, index) = workspace()
        let result = try NoteRenamer.rename("Old.md", to: "New Name", root: v.root, index: index)
        #expect(result.newID == "New Name.md" && !v.exists("Old.md") && v.exists("New Name.md"))
        #expect(result.skipped.isEmpty)
        #expect(v.read("A.md") == "name [[New Name]] alias [[New Name|shown]] head [[New Name#Part]] embed ![[New Name]] path [[New Name.md]] lower [[New Name]] end")
        #expect(v.read("Sub/B.md") == "path [[New Name]] and [[Sub/Other]]")
        #expect(v.read("New Name.md") == "self [[New Name]] and [[New Name#Head|me]]")          // the note's own links too
        #expect(v.read("Sub/Other.md") == "[[New Name]] stays pointed here: [[Other]]")
        #expect(v.read("Unrelated.md") == "[[Nothing]] and [[Older]] and ```[[Old]]```\n```\n[[Old]]\n```\n")   // untouched, byte for byte
        #expect(Set(result.rewritten) == ["A.md", "Sub/B.md", "New Name.md", "Sub/Other.md"])
    }

    @Test func aNoteMovesToAnotherFolderAndPathLinksFollow() throws {
        let (v, index) = workspace()
        v.write("Areas/Keep.md", "kept")
        let result = try NoteRenamer.move("Sub/Other.md", into: "Areas", root: v.root, index: index)
        #expect(result.newID == "Areas/Other.md" && !v.exists("Sub/Other.md") && v.exists("Areas/Other.md"))
        #expect(v.read("Sub/B.md") == "path [[Old]] and [[Areas/Other]]")          // a link by path follows; one by name still finds it
        #expect(v.read("Areas/Other.md") == "[[Old]] stays pointed here: [[Other]]")
    }

    @Test func aNoteIsNotMovedWhereItCouldLoseDataOrMakeNoSense() throws {
        let v = ScratchWorkspace()
        v.write("A/Same.md", "in A")
        v.write("B/Same.md", "in B")
        v.write("C/Other.md", "other")
        let index = WorkspaceIndexer.build(root: v.root)
        #expect(throws: OperationError.alreadyExists("Same.md")) { try NoteRenamer.move("A/Same.md", into: "B", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try NoteRenamer.move("A/Same.md", into: "Missing", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try NoteRenamer.move("A/Nope.md", into: "C", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try NoteRenamer.move("A/Same.md", into: "", root: v.root, index: index) }       // never the top level
        #expect(v.read("A/Same.md") == "in A" && v.read("B/Same.md") == "in B")                      // nothing changed
        #expect(try NoteRenamer.move("A/Same.md", into: "A", root: v.root, index: index) == RenameResult(newID: "A/Same.md", rewritten: [], skipped: []))   // already there
    }

    @Test func linksInPropertiesAndTablesFollowTheRename() throws {
        let v = ScratchWorkspace()
        v.write("Old.md", "")
        v.write("P.md", "---\nrelated: \"[[Old]]\"\n---\n| a |\n|---|\n| [[Old\\|shown]] |\n")
        let result = try NoteRenamer.rename("Old.md", to: "New", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.rewritten == ["P.md"])
        #expect(v.read("P.md") == "---\nrelated: \"[[New]]\"\n---\n| a |\n|---|\n| [[New\\|shown]] |\n")
    }

    @Test func aCaseOnlyChangeRenamesTheSameFile() throws {
        let v = ScratchWorkspace()
        v.write("Plan.md", "body")
        #expect(try WorkspaceOperations.rename("Plan.md", to: "plan", root: v.root) == "plan.md")
        let names = try FileManager.default.contentsOfDirectory(atPath: v.root.path)
        #expect(names == ["plan.md"] && v.read("plan.md") == "body")       // no leftover temporary name
    }

    @Test func aTypedExtensionDoesNotMakeANameWithTwo() throws {
        let v = ScratchWorkspace()
        v.write("Plan.md", "")
        #expect(try WorkspaceOperations.rename("Plan.md", to: "Other.md", root: v.root) == "Other.md")
    }

    @Test func pathLinksStayPaths() throws {
        let v = ScratchWorkspace()
        v.write("Sub/Old.md", ""); v.write("Sub/Elsewhere/Old.md", "")
        v.write("A.md", "[[Sub/Old]] [[Sub/Old.md]] [[Elsewhere/Old]]")
        let result = try NoteRenamer.rename("Sub/Old.md", to: "Fresh", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newID == "Sub/Fresh.md")
        #expect(v.read("A.md") == "[[Sub/Fresh]] [[Sub/Fresh.md]] [[Elsewhere/Old]]")
    }

    @Test func aNameSharedWithAnotherNoteBecomesAPath() throws {
        let v = ScratchWorkspace()
        v.write("A/Draft.md", ""); v.write("B/Final.md", "")
        v.write("Index.md", "[[Draft]]")
        let result = try NoteRenamer.rename("A/Draft.md", to: "Final", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newID == "A/Final.md")
        #expect(v.read("Index.md") == "[[A/Final]]")        // "[[Final]]" would now be ambiguous
    }

    @Test func linksToAnotherNoteWithTheSameNameAreLeftAlone() throws {
        let v = ScratchWorkspace()
        v.write("A/Same.md", ""); v.write("B/Same.md", "")
        v.write("B/Reader.md", "[[Same]]")           // resolves to B/Same.md, beside it
        v.write("Top.md", "[[A/Same]]")
        _ = try NoteRenamer.rename("A/Same.md", to: "Renamed", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(v.read("B/Reader.md") == "[[Same]]" && v.read("Top.md") == "[[A/Renamed]]")
    }

    @Test func caseOnlyRename() throws {
        let v = ScratchWorkspace()
        v.write("note.md", "x"); v.write("Ref.md", "[[note]]")
        let result = try NoteRenamer.rename("note.md", to: "Note", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newID == "Note.md" && v.read("Ref.md") == "[[Note]]")
        #expect(WorkspaceIndexer.build(root: v.root).notes.map(\.id).sorted() == ["Note.md", "Ref.md"])
    }

    @Test func refusesToOverwriteAndKeepsEverything() throws {
        let (v, index) = workspace()
        #expect(throws: OperationError.alreadyExists("A")) { try NoteRenamer.rename("Old.md", to: "A", root: v.root, index: index) }
        #expect(v.exists("Old.md") && v.read("A.md")!.contains("[[Old]]"))
        #expect(try NoteRenamer.rename("Old.md", to: "Old", root: v.root, index: index).newID == "Old.md")
    }

    @Test func aNoteThatCannotBeRewrittenIsReportedNotTouched() throws {
        let v = ScratchWorkspace()
        v.write("Old.md", "")
        v.write("Ok.md", "[[Old]]")
        let bad = v.root.appendingPathComponent("Binary.md")
        let bytes = Data("[[Old]]".utf8) + Data([0xFF, 0xFE])         // not valid UTF-8: opens read-only, so it is never rewritten
        try bytes.write(to: bad)
        let result = try NoteRenamer.rename("Old.md", to: "New", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.rewritten == ["Ok.md"] && result.skipped.map(\.id) == ["Binary.md"])
        #expect(try Data(contentsOf: bad) == bytes)
    }
}

@Suite struct FolderMoveTests {
    func workspace() -> ScratchWorkspace {
        let v = ScratchWorkspace()
        v.write("Projects/Alpha/One.md", "to [[Projects/Alpha/Two]] and [[Two]] and [[Alpha/Two]] and self [[Projects/Alpha/One|me]]")
        v.write("Projects/Alpha/Two.md", "back [[Projects/Alpha/One.md]] out [[Elsewhere]]")
        v.write("Projects/Alpha/Deep/Three.md", "deep")
        v.write("Areas/Elsewhere.md", "path [[Projects/Alpha/Two#Head|shown]] bare [[One]] embed ![[Projects/Alpha/Deep/Three]] other [[Areas/Elsewhere]]")
        v.write("Resources/Other.md", "[[Projects/Alpha/Two]] ```[[Projects/Alpha/Two]]```")
        v.write("Archive/Old.md", "old")
        return v
    }

    @Test func aFolderMovesWithItsNotesAndPathLinksFollow() throws {
        let v = workspace()
        let result = try FolderMover.move("Projects/Alpha", into: "Areas", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newPath == "Areas/Alpha" && result.skipped.isEmpty)
        #expect(!v.exists("Projects/Alpha/One.md") && v.exists("Areas/Alpha/One.md") && v.exists("Areas/Alpha/Deep/Three.md"))
        #expect(result.moves["Projects/Alpha/Deep/Three.md"] == "Areas/Alpha/Deep/Three.md" && result.moves.count == 3)
        // full paths are updated; bare names and the end of a path still name the note, so they are left alone
        #expect(v.read("Areas/Alpha/One.md") == "to [[Areas/Alpha/Two]] and [[Two]] and [[Alpha/Two]] and self [[Areas/Alpha/One|me]]")
        #expect(v.read("Areas/Alpha/Two.md") == "back [[Areas/Alpha/One.md]] out [[Elsewhere]]")
        #expect(v.read("Areas/Elsewhere.md") == "path [[Areas/Alpha/Two#Head|shown]] bare [[One]] embed ![[Areas/Alpha/Deep/Three]] other [[Areas/Elsewhere]]")
        #expect(v.read("Resources/Other.md") == "[[Areas/Alpha/Two]] ```[[Projects/Alpha/Two]]```")          // code is not a link
        #expect(v.read("Archive/Old.md") == "old")
        #expect(Set(result.rewritten) == ["Areas/Alpha/One.md", "Areas/Alpha/Two.md", "Areas/Elsewhere.md", "Resources/Other.md"])
        #expect(WorkspaceIndexer.build(root: v.root).backlinks["Areas/Alpha/Two.md"]?.count == 3)                // every link still resolves
    }

    @Test func aFolderIsMergedIntoOneThatIsThereAndNothingIsReplaced() throws {
        let v = ScratchWorkspace()
        v.write("2026/2026-12-18.md", "stray, [[2026/2026-12-19]]")
        v.write("2026/2026-12-19.md", "stray, clashing")
        v.write("2026/2026-12-20.md", "the same")
        v.write("2026/Photo.png", "not a note")
        v.write("Planner/2026/2026-12-19.md", "the planner's own")
        v.write("Planner/2026/2026-12-20.md", "the same")
        v.write("Areas/Link.md", "[[2026/2026-12-18]]")
        let result = try FolderMover.merge("2026", into: "Planner/2026", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        // the copy is trashed and counts as moved to the one that is there; the one that differs stays
        #expect(result.moves == ["2026/2026-12-18.md": "Planner/2026/2026-12-18.md", "2026/2026-12-20.md": "Planner/2026/2026-12-20.md"] && result.left == ["2026/2026-12-19.md"] && result.skipped.isEmpty)
        #expect(!v.exists("2026/2026-12-20.md") && v.read("Planner/2026/2026-12-20.md") == "the same")
        #expect(v.read("Planner/2026/2026-12-18.md") == "stray, [[2026/2026-12-19]]" && v.read("Planner/2026/2026-12-19.md") == "the planner's own")
        #expect(v.read("2026/2026-12-19.md") == "stray, clashing")        // what clashes, and what is not a note, stays where it is
        #expect(v.exists("2026/Photo.png") && !result.isEmptied)
        #expect(v.read("Areas/Link.md") == "[[2026/2026-12-18]]" && WorkspaceIndexer.build(root: v.root).backlinks["Planner/2026/2026-12-18.md"] == ["Areas/Link.md"])   // the end of its path: still names it
    }

    @Test func aHiddenFileDoesNotHideTheNotesNextToIt() {
        let v = ScratchWorkspace()
        for n in 1...30 { v.write("Folder/Note \(n).md", "n") }
        v.write("Folder/.DS_Store", "")
        v.write("Folder/.hidden/Inside.md", "in a hidden folder")
        #expect(WorkspaceIndexer.build(root: v.root).notes.count == 30)
    }

    @Test func ofTwoNotesThatDifferOneThatNobodyWroteInGivesWay() throws {
        let v = ScratchWorkspace()
        v.write("2026/Mine.md", "what I wrote")                  // the one at the top is written in, the planner's is only the template
        v.write("Planner/2026/Mine.md", "# Day\n")
        v.write("2026/Blank.md", "# Day\n")                       // and here the other way about
        v.write("Planner/2026/Blank.md", "what I wrote there")
        v.write("2026/Both.md", "one")
        v.write("Planner/2026/Both.md", "other")
        let result = try FolderMover.merge("2026", into: "Planner/2026", blank: Data("# Day\n".utf8), root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(v.read("Planner/2026/Mine.md") == "what I wrote" && !v.exists("2026/Mine.md"))
        #expect(v.read("Planner/2026/Blank.md") == "what I wrote there" && !v.exists("2026/Blank.md"))
        #expect(v.read("Planner/2026/Both.md") == "other" && v.read("2026/Both.md") == "one" && result.left == ["2026/Both.md"])
        #expect(result.moves["2026/Mine.md"] == "Planner/2026/Mine.md" && result.moves["2026/Blank.md"] == "Planner/2026/Blank.md")
    }

    @Test func aFolderThatIsMergedEmptyIsRemoved() throws {
        let v = ScratchWorkspace()
        v.write("2025/a.md", "a")
        v.write("2025/.DS_Store", "")
        v.write("Planner/2025/b.md", "b")
        let result = try FolderMover.merge("2025", into: "Planner/2025", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.isEmptied && result.left.isEmpty && !v.exists("2025") && v.exists("Planner/2025/a.md") && v.exists("Planner/2025/b.md"))
    }

    @Test func aFolderMovesToTheTopOfTheWorkspace() throws {
        let v = workspace()
        let result = try FolderMover.move("Projects/Alpha", into: "", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newPath == "Alpha" && v.exists("Alpha/Two.md"))
        #expect(v.read("Resources/Other.md") == "[[Alpha/Two]] ```[[Projects/Alpha/Two]]```")
    }

    @Test func movesThatCouldLoseDataAreRefused() throws {
        let v = workspace()
        v.write("Areas/Alpha/Clash.md", "already a folder called Alpha there")
        let index = WorkspaceIndexer.build(root: v.root)
        #expect(throws: OperationError.alreadyExists("Alpha")) { try FolderMover.move("Projects/Alpha", into: "Areas", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.move("Projects", into: "Projects/Alpha", root: v.root, index: index) }     // into itself
        #expect(throws: (any Error).self) { try FolderMover.move("Projects", into: "Projects", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.move("Nope", into: "Areas", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.move("Archive", into: "Missing", root: v.root, index: index) }
        #expect(v.exists("Projects/Alpha/One.md") && v.read("Resources/Other.md") == "[[Projects/Alpha/Two]] ```[[Projects/Alpha/Two]]```")   // nothing changed
        #expect(try FolderMover.move("Projects", into: "", root: v.root, index: index).moves.isEmpty)       // already there: nothing to do
    }

    @Test func aFolderIsRenamedWhereItIsAndPathLinksFollow() throws {
        let v = workspace()
        let result = try FolderMover.rename("Projects/Alpha", to: "  Gamma ", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newPath == "Projects/Gamma" && result.skipped.isEmpty)
        #expect(!v.exists("Projects/Alpha") && v.exists("Projects/Gamma/One.md") && v.exists("Projects/Gamma/Deep/Three.md"))
        // a link that named the folder by its old name (`Alpha/Two`) would no longer find the note, so it gets the full path; a bare name still does
        #expect(v.read("Projects/Gamma/One.md") == "to [[Projects/Gamma/Two]] and [[Two]] and [[Projects/Gamma/Two]] and self [[Projects/Gamma/One|me]]")
        #expect(v.read("Areas/Elsewhere.md") == "path [[Projects/Gamma/Two#Head|shown]] bare [[One]] embed ![[Projects/Gamma/Deep/Three]] other [[Areas/Elsewhere]]")
        #expect(WorkspaceIndexer.build(root: v.root).backlinks["Projects/Gamma/Two.md"]?.count == 3)
    }

    @Test func aFolderCanBeRenamedToAnotherSpellingOfItsName() throws {
        let v = workspace()
        let result = try FolderMover.rename("Archive", to: "ARCHIVE", root: v.root, index: WorkspaceIndexer.build(root: v.root))
        #expect(result.newPath == "ARCHIVE" && v.read("ARCHIVE/Old.md") == "old")
        #expect(try FileManager.default.contentsOfDirectory(atPath: v.root.path).contains("ARCHIVE"))
    }

    @Test func aRenameThatCouldLoseDataOrMakeNoSenseIsRefused() throws {
        let v = workspace()
        let index = WorkspaceIndexer.build(root: v.root)
        #expect(throws: OperationError.alreadyExists("Areas")) { try FolderMover.rename("Archive", to: "Areas", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.rename("Archive", to: "a/b", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.rename("Archive", to: ".hidden", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.rename("Archive", to: "  ", root: v.root, index: index) }
        #expect(throws: (any Error).self) { try FolderMover.rename("Nope", to: "Other", root: v.root, index: index) }
        #expect(v.exists("Archive/Old.md") && !v.exists("a"))
        #expect(try FolderMover.rename("Archive", to: "Archive", root: v.root, index: index).moves.isEmpty)       // as it was: nothing to do
    }

    @Test func aRenamedFolderKeepsItsPlaceAmongItsFolders() {
        var s = WorkspaceState()
        s.pins = ["Projects/Alpha/One.md"]
        s.folderOrder = ["Projects": ["Zed", "Alpha", "Beta"], "Projects/Alpha": ["Deep"]]
        s.renamedFolder(from: "Projects/Alpha", to: "Projects/Gamma")
        #expect(s.folderOrder["Projects"] == ["Zed", "Gamma", "Beta"] && s.folderOrder["Projects/Gamma"] == ["Deep"] && s.folderOrder["Projects/Alpha"] == nil)
        #expect(s.pins == ["Projects/Gamma/One.md"])
        s.renamedFolder(from: "Elsewhere", to: "Other")       // a folder with no saved place has none after
        #expect(s.folderOrder[""] == nil)
    }

    @Test func stateFollowsAMovedFolder() {
        var s = WorkspaceState()
        s.pins = ["Projects/Alpha/One.md", "Archive/Old.md"]
        s.sortByFolder = ["Projects/Alpha": .title, "Projects/Alpha/Deep": .title, "": .modified]
        s.folderOrder = ["": ["Projects", "Areas"], "Projects": ["Alpha", "Beta"], "Projects/Alpha": ["Deep"]]
        s.dailyNote = DailyNoteSettings(template: "Projects/Alpha/T.md")
        s.movedFolder(from: "Projects/Alpha", to: "Areas/Alpha")
        #expect(s.pins == ["Areas/Alpha/One.md", "Archive/Old.md"])
        #expect(Set(s.sortByFolder.keys) == ["Areas/Alpha", "Areas/Alpha/Deep", ""])
        #expect(s.folderOrder["Projects"] == ["Beta"] && s.folderOrder["Areas/Alpha"] == ["Deep"] && s.folderOrder[""] == ["Projects", "Areas"])
        #expect(s.dailyNote.template == "Areas/Alpha/T.md")
        s.placeFolder("Alpha", in: "Areas", among: ["Zed", "Alpha"], at: 0)
        #expect(s.folderOrder["Areas"] == ["Alpha", "Zed"])
    }
}

@Suite struct StateWriterTests {
    @Test func savesOffTheCallerAndTheNewestStateWins() throws {
        let v = ScratchWorkspace()
        let writer = WorkspaceStateWriter()
        for i in 0..<50 {
            var s = WorkspaceState(); s.pins = ["note \(i).md"]
            writer.save(s, to: v.root, onFailure: { _ in Issue.record("the save failed") })
        }
        writer.flush()                                                                      // everything queued is in the file now
        #expect(try WorkspaceStateFile.load(from: v.root).state.pins == ["note 49.md"])
    }

    @Test func theSortOfAPlaceIsItsFoldersAndAllNotesAndTagsShareTheDefault() {
        var s = WorkspaceState()
        s.setSort(.title, for: .folder("A"))
        s.setSort(.created, for: .tag("x"))
        #expect(s.sort(for: .folder("A")) == .title && s.sort(for: .folder("B")) == .created)
        #expect(s.sort(for: nil) == .created && s.sort(for: .allNotes) == .created && s.defaultSort == .created)
    }

    @Test func isIdleOnceEverySaveIsWritten() throws {
        let v = ScratchWorkspace()
        let writer = WorkspaceStateWriter()
        #expect(writer.isIdle)
        for _ in 0..<10 { writer.save(WorkspaceState(), to: v.root, onFailure: { _ in }) }
        writer.flush()
        #expect(writer.isIdle)
    }

    @Test func updateChangesTheFileAsItIsNowAndNothingElse() throws {
        let v = ScratchWorkspace()
        var first = WorkspaceState(); first.pins = ["a.md"]
        try WorkspaceStateFile.save(first, to: v.root)
        var other = first; other.pins.append("b.md"); other.folderOrder["X"] = ["y"]     // another device wrote after this one read
        try WorkspaceStateFile.save(other, to: v.root)
        let result = try WorkspaceStateFile.update(in: v.root) { $0.togglePin("c.md") }
        #expect(result.pins == ["a.md", "b.md", "c.md"] && result.folderOrder["X"] == ["y"])
        #expect(try WorkspaceStateFile.load(from: v.root).state == result)
        #expect(WorkspaceStateFile.onDisk(in: v.root) == result)
    }

    @Test func updateNeverReplacesAFileItCannotRead() throws {
        let v = ScratchWorkspace()
        let file = WorkspaceStateFile.url(in: v.root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        #expect(throws: (any Error).self) { try WorkspaceStateFile.update(in: v.root) { $0.togglePin("a.md") } }
        #expect(try Data(contentsOf: file) == Data("not json".utf8))
        #expect(WorkspaceStateFile.onDisk(in: v.root) == nil)
        #expect(WorkspaceStateFile.onDisk(in: ScratchWorkspace().root) == nil)                  // no file
    }

    @Test func aSaveKeepsWhatAnotherDeviceWroteSinceTheFileWasRead() throws {
        let v = ScratchWorkspace()
        var read = WorkspaceState(); read.pins = ["a.md"]
        try WorkspaceStateFile.save(read, to: v.root)
        let writer = WorkspaceStateWriter()
        writer.startFrom(read)
        var phone = read; phone.pins.append("phone.md"); phone.setSort(.title, forFolder: "X")
        try WorkspaceStateFile.save(phone, to: v.root)                                            // written after this device read the file
        var mac = read; mac.pins.append("mac.md"); mac.expandedFolders = ["Y"]
        let saved = LockedState()
        writer.save(mac, to: v.root, onSaved: { saved.set($0) }, onFailure: { _ in Issue.record("the save failed") })
        writer.flush()
        let file = try WorkspaceStateFile.load(from: v.root).state
        #expect(file.pins == ["a.md", "mac.md", "phone.md"] && file.sort(forFolder: "X") == .title && file.expandedFolders == ["Y"])
        #expect(saved.value == file)                                                          // and the caller is told what is in it
    }

    @Test func eachSaveBuildsOnWhatTheLastOneWrote() throws {
        let v = ScratchWorkspace()
        var read = WorkspaceState(); read.pins = ["a.md"]
        try WorkspaceStateFile.save(read, to: v.root)
        let writer = WorkspaceStateWriter()
        writer.startFrom(read)
        var phone = read; phone.pins.append("phone.md")
        try WorkspaceStateFile.save(phone, to: v.root)
        var mac = read; mac.pins.append("mac.md")
        writer.save(mac, to: v.root, onFailure: { _ in Issue.record("the save failed") })
        writer.flush()
        mac.pins.removeAll { $0 == "mac.md" }                                                 // taken away again here
        writer.save(mac, to: v.root, onFailure: { _ in Issue.record("the save failed") })
        writer.flush()
        #expect(try WorkspaceStateFile.load(from: v.root).state.pins == ["a.md", "phone.md"])
    }

    @Test func whatTheCallerHasNotTakenUpIsNotTakenAwayByTheNextSave() throws {
        let v = ScratchWorkspace()
        var read = WorkspaceState(); read.pins = ["a.md"]
        try WorkspaceStateFile.save(read, to: v.root)
        let writer = WorkspaceStateWriter()
        writer.startFrom(read)
        var phone = read; phone.pins.append("phone.md")
        try WorkspaceStateFile.save(phone, to: v.root)
        var mac = read; mac.setSort(.title, forFolder: "X")
        writer.save(mac, to: v.root, onFailure: { _ in Issue.record("the save failed") })
        writer.flush()                                   // the file holds the phone's pin; this device has not shown it yet
        mac.setSort(.created, forFolder: "Y")
        writer.save(mac, to: v.root, onFailure: { _ in Issue.record("the save failed") })
        writer.flush()
        let file = try WorkspaceStateFile.load(from: v.root).state
        #expect(file.pins == ["a.md", "phone.md"] && file.sort(forFolder: "X") == .title && file.sort(forFolder: "Y") == .created)
    }

    @Test func twoDevicesWritingAtOnceLoseNothing() async throws {
        let v = ScratchWorkspace()
        let root = v.root
        let writer = WorkspaceStateWriter()
        let mac = Task.detached {                                   // the Mac: settings it holds, which only grow here
            var settings = WorkspaceState()
            for i in 0..<60 {
                settings.setSort(.title, forFolder: "mac \(i)")
                writer.save(settings, to: root, onFailure: { _ in Issue.record("the save failed") })
            }
        }
        let phone = Task.detached {                                 // the phone: a fresh read and write each time
            for i in 0..<60 { try WorkspaceStateFile.update(in: root) { $0.setSort(.created, forFolder: "phone \(i)") } }
        }
        _ = await mac.result
        try await phone.value
        writer.flush()
        let file = try WorkspaceStateFile.load(from: root).state
        #expect((0..<60).allSatisfy { file.sortByFolder["mac \($0)"] == .title && file.sortByFolder["phone \($0)"] == .created })
    }

    @Test func aSaveNeverReplacesAFileItCannotRead() throws {
        let v = ScratchWorkspace()
        let file = WorkspaceStateFile.url(in: v.root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let writer = WorkspaceStateWriter()
        let failed = LockedFlag()
        var mac = WorkspaceState(); mac.pins = ["a.md"]
        writer.save(mac, to: v.root, onFailure: { _ in failed.set() })
        writer.flush()
        #expect(failed.value)
        #expect(try Data(contentsOf: file) == Data("not json".utf8))
    }

    @Test func aSaveWithNoFileWritesTheSettingsAsTheyAre() throws {
        let v = ScratchWorkspace()
        let writer = WorkspaceStateWriter()
        var mac = WorkspaceState(); mac.pins = ["a.md"]; mac.dailyNote.enabled = true
        writer.save(mac, to: v.root, onFailure: { _ in Issue.record("the save failed") })
        writer.flush()
        #expect(try WorkspaceStateFile.load(from: v.root).state == mac)
    }

    @Test func aFailedSaveIsReported() throws {
        let writer = WorkspaceStateWriter()
        let missing = URL(fileURLWithPath: "/dev/null/not-a-folder")
        let failed = LockedFlag()
        var settings = WorkspaceState(); settings.pins = ["a.md"]
        writer.save(settings, to: missing, onFailure: { _ in failed.set() })
        writer.flush()
        #expect(failed.value)
    }
}

private final class LockedState: @unchecked Sendable {
    private let lock = NSLock(); private var state: WorkspaceState?
    func set(_ new: WorkspaceState) { lock.withLock { state = new } }
    var value: WorkspaceState? { lock.withLock { state } }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock(); private var flag = false
    func set() { lock.withLock { flag = true } }
    var value: Bool { lock.withLock { flag } }
}

@Suite struct ThumbnailChoiceTests {
    @Test func theFirstPictureTheWorkspaceHasIsChosen() {
        let v = ScratchWorkspace()
        v.write("_attachments/first.png", "x"); v.write("_attachments/second.jpg", "x"); v.write("Sub/local.heic", "x"); v.write("doc.pdf", "x")
        v.write("A.md", "intro ![[gone.png]] then ![[second.jpg]] then ![[first.png]]")                          // a missing one is skipped
        v.write("B.md", "![web](https://example.com/a.png) ![[doc.pdf]] ![[Other Note]] ![pic](_attachments/first.png)")  // web, pdf and notes are not pictures
        v.write("Sub/C.md", "![mine](local.heic)")                                                               // relative to the note
        v.write("D.md", "no pictures, only [[A]] and `![[first.png]]`")
        let index = WorkspaceIndexer.build(root: v.root)
        #expect(index.thumbnailAttachment(for: "A.md") == "_attachments/second.jpg")
        #expect(index.thumbnailAttachment(for: "B.md") == "_attachments/first.png")
        #expect(index.thumbnailAttachment(for: "Sub/C.md") == "Sub/local.heic")
        #expect(index.thumbnailAttachment(for: "D.md") == nil)
        #expect(EmbedFinder.images(in: "![[a.png]] ![[b.png]] ![[c.png]] ![[d.png]]").map(\.raw) == ["a.png", "b.png", "c.png"])
        // unchanged notes keep their pictures across a re-scan
        #expect(WorkspaceIndexer.build(root: v.root, previous: index).thumbnailAttachment(for: "A.md") == "_attachments/second.jpg")
    }
}

@Suite struct TrashFolderTests {
    @Test func onlyAFolderThatIsThereGoes() throws {
        let v = ScratchWorkspace()
        v.write("Sub/A.md", "a")
        #expect(throws: OperationError.notFound("Gone")) { try WorkspaceOperations.trashFolder("Gone", root: v.root) }
        #expect(throws: OperationError.notFound("A.md")) { try WorkspaceOperations.trashFolder("Sub/A.md", root: v.root) }      // a note is not a folder
        #expect(throws: OperationError.notFound("Sub")) { try WorkspaceOperations.trash("Sub", root: v.root) }                  // nor a folder a note
        #expect(throws: OperationError.self) { try WorkspaceOperations.trashFolder("", root: v.root) }                          // never the workspace itself
        #expect(v.exists("Sub/A.md"))
    }
}

@Suite struct RemovedFolderTests {
    @Test func theSettingsOfADeletedFolderAndWhatIsInItGo() {
        var state = WorkspaceState()
        state.pins = ["Old/A.md", "Old/Sub/B.md", "Older/C.md", "Keep/D.md"]
        state.sortByFolder = ["Old": .title, "Old/Sub": .title, "Older": .created]
        state.folderOrder = ["": ["Keep", "Old", "Older"], "Old": ["Sub"], "Old/Sub": ["Deep"]]
        state.folds = ["Old/A.md": ["1|A|0"], "Keep/D.md": ["1|D|0"]]
        state.expandedFolders = ["Old", "Old/Sub", "Keep"]
        state.removedFolder("Old")
        #expect(state.pins == ["Older/C.md", "Keep/D.md"])      // "Older" only starts with the same letters
        #expect(Set(state.sortByFolder.keys) == ["Older"])
        #expect(state.folderOrder == ["": ["Keep", "Older"]])
        #expect(Set(state.folds.keys) == ["Keep/D.md"])
        #expect(state.expandedFolders == ["Keep"])
    }
}

@Suite struct NeighbourTests {
    private func groups(_ ids: [[String]]) -> [NoteGroup] { ids.map { NoteGroup(title: "", notes: $0.map { NoteRecord.stub($0) }) } }

    @Test func theNoteAfterIsTheNeighbourElseTheOneBefore() {
        let list = groups([["a.md", "b.md"], ["c.md"]])      // sections are one list, top to bottom
        #expect(NoteListing.neighbour(of: "a.md", in: list) == "b.md")
        #expect(NoteListing.neighbour(of: "b.md", in: list) == "c.md")
        #expect(NoteListing.neighbour(of: "c.md", in: list) == "b.md")
    }

    @Test func thereIsNoneForTheOnlyNoteOrOneThatIsNotListed() {
        #expect(NoteListing.neighbour(of: "a.md", in: groups([["a.md"]])) == nil)
        #expect(NoteListing.neighbour(of: "x.md", in: groups([["a.md", "b.md"]])) == nil)
        #expect(NoteListing.neighbour(of: "a.md", in: []) == nil)
    }
}
