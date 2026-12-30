import Foundation
import Testing
@testable import NoahOSCore

@Suite struct NotePathTests {
    @Test func aNotesNameEndsInMdInAnyCase() {
        #expect(NotePath.isNote("Plan.md") && NotePath.isNote("Plan.MD") && !NotePath.isNote("Plan.png") && !NotePath.isNote("Plan"))
    }

    @Test func theIdIsTheFolderAndTheTitleWithTheSuffix() {
        #expect(NotePath.id(folder: "", title: "Plan") == "Plan.md")
        #expect(NotePath.id(folder: "Work/2026", title: "Plan") == "Work/2026/Plan.md")
    }

    @Test func theSuffixIsTakenOffOnlyWhenItIsThere() {
        #expect(NotePath.withoutSuffix("Work/Plan.md") == "Work/Plan" && NotePath.withoutSuffix("work/plan.MD") == "work/plan")
        #expect(NotePath.withoutSuffix("Work/Plan") == "Work/Plan")
    }

    @Test func theTitleIsTheFilesNameWithoutTheSuffix() {
        #expect(NotePath.title(of: "Work/Plan.md") == "Plan" && NotePath.title(of: "Plan.md") == "Plan")
        #expect(NotePath.title(of: URL(fileURLWithPath: "/workspace/Work/Plan.md")) == "Plan")
    }
}

@Suite struct SidebarHelpersTests {
    @Test func aPlaceIsNamedAfterItsFolderItsTagOrAllNotes() {
        #expect(SidebarItem.allNotes.title == "All Notes" && SidebarItem.folder("Work/2026").title == "2026" && SidebarItem.tag("idea").title == "#idea")
    }

    @Test func aTopFolderThatOnlyHoldsFoldersIsAGroup() {
        let tree = WorkspaceIndexer.folderTree(counts: ["Projects": 3, "Projects/A": 2, "Projects/B": 1, "Meetings": 5, "Areas": 2, "Areas/C": 1],
                                           ownCounts: ["Projects/A": 2, "Projects/B": 1, "Meetings": 5, "Areas": 1, "Areas/C": 1])
        let byName = Dictionary(uniqueKeysWithValues: tree.map { ($0.name, $0) })
        #expect(byName["Projects"]?.isGroup == true)      // folders and no note of its own
        #expect(byName["Meetings"]?.isGroup == false)      // notes and no folder
        #expect(byName["Areas"]?.isGroup == false)         // a note of its own: not hidden behind a heading
    }

    @Test func theInboxAndThePlannerAreSplitOffTheOtherFolders() {
        var state = WorkspaceState()
        state.dailyNote.enabled = true
        state.goals.plannerFolder = "Planner"
        let tree = WorkspaceIndexer.folderTree(counts: ["Inbox": 1, "Notes": 2, "Planner": 1, "Planner/2026": 1])
        let sections = state.sidebarSections(of: tree)
        #expect(sections.inbox?.id == "Inbox" && sections.planner?.id == "Planner" && sections.planner?.children?.map(\.id) == ["Planner/2026"])
        #expect(sections.others.map(\.id) == ["Notes"])
        // each a row that does not open out, with its own symbol
        #expect(sections.plannerRow?.folder.id == "Planner" && sections.plannerRow?.symbol == "text.book.closed" && sections.inboxRow?.folder.id == "Inbox" && sections.inboxRow?.symbol == "tray")
        #expect(sections.plannerRow?.folder.children == nil && sections.inboxRow?.folder.children == nil)
        state.inbox.enabled = false
        #expect(state.sidebarSections(of: tree).inboxRow == nil && state.sidebarSections(of: tree).plannerRow?.folder.id == "Planner")
    }
}

@MainActor @Suite struct DebouncerTests {
    @Test func onlyTheLastRequestRuns() async throws {
        let debouncer = Debouncer()
        var ran: [Int] = []
        for n in 1...3 { debouncer.schedule(after: .milliseconds(40)) { ran.append(n) } }
        try await Task.sleep(for: .milliseconds(200))
        #expect(ran == [3])
    }

    @Test func aCancelledRequestDoesNotRun() async throws {
        let debouncer = Debouncer()
        var ran = false
        debouncer.schedule(after: .milliseconds(40)) { ran = true }
        debouncer.cancel()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!ran)
    }

    @Test func workDoneOffMainGivesItsResultBack() async throws {
        let value = await offMain { 6 * 7 }
        let thrown: Int? = try? await offMain { throw CocoaError(.fileNoSuchFile) }
        #expect(value == 42 && thrown == nil)
    }
}
