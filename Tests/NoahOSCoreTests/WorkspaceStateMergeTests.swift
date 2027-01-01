import Testing
import Foundation
@testable import NoahOSCore

/// The settings two devices change at once (invented paths): what the file held when this device last read it (`base`), what this
/// device has made of it (`local`), and what the file holds now (`remote`).
@Suite struct WorkspaceStateMergeTests {
    private func state(_ change: (inout WorkspaceState) -> Void = { _ in }) -> WorkspaceState { var s = WorkspaceState(); change(&s); return s }
    private func merged(_ base: WorkspaceState, local: WorkspaceState, remote: WorkspaceState) -> WorkspaceState { .merged(base: base, local: local, remote: remote) }

    @Test func aChangeNotMadeHereIsTheFilesAndOneNotMadeThereIsOurs() {
        let base = state { $0.pins = ["a.md"]; $0.defaultSort = .title }
        let changed = state { $0.pins = ["a.md", "b.md"]; $0.defaultSort = .created; $0.dailyNote.enabled = true }
        #expect(merged(base, local: base, remote: changed) == changed)
        #expect(merged(base, local: changed, remote: base) == changed)
        #expect(merged(base, local: changed, remote: changed) == changed)
    }

    /// Every field of the settings is merged: a save starts from the file and takes over only what the merge names, so a field it leaves out is thrown away on every save
    /// (Career Discovery's switch was). A field added to `WorkspaceState` must be changed here too, or the first check fails.
    @Test func everyFieldChangedHereIsKeptWhenItIsWrittenOverTheFile() {
        let defaults = WorkspaceState()
        let local = state {
            $0.version = 2
            $0.pins = ["a.md"]
            $0.sortByFolder = ["Notes": .title]
            $0.folderOrder = ["": ["B", "A"]]
            $0.folds = ["a.md": ["h1"]]
            $0.expandedFolders = ["Notes"]
            $0.usedSuggestions = ["call sam"]
            $0.dailyNote.enabled = true
            $0.timeline.birthday = "1990-01-01"
            $0.granola.enabled = true
            $0.goals.plannerFolder = "Plans"
            $0.feed.folder = "Feeds"
            $0.inbox.folder = "In"
            $0.mcp.readAll = false
            $0.career.enabled = true
            $0.theme = .noahShrader
            $0.accent = .rust
            $0.linkChips = true
        }
        let unchanged = zip(Mirror(reflecting: local).children, Mirror(reflecting: defaults).children)
            .filter { String(describing: $0.0.value) == String(describing: $0.1.value) }.compactMap(\.0.label)
        #expect(unchanged.isEmpty, "not changed by this test: \(unchanged)")
        #expect(merged(defaults, local: local, remote: defaults) == local)
    }

    @Test func aThemeChosenOnOneDeviceIsKeptOverAnotherDevicesOtherChange() {
        let base = state()
        let local = state { $0.theme = .noahShrader }
        let remote = state { $0.pins = ["a.md"] }
        let result = merged(base, local: local, remote: remote)
        #expect(result.theme == .noahShrader && result.pins == ["a.md"])
        #expect(merged(base, local: base, remote: local).theme == .noahShrader)
    }

    @Test func suggestionsUsedOnTwoDevicesAreBothKept() {
        let base = state { $0.usedSuggestions = ["call sam"] }
        let local = state { $0.usedSuggestions = ["call sam", "send brit the mockup"] }
        let remote = state { $0.usedSuggestions = ["call sam", "update jira"] }
        #expect(merged(base, local: local, remote: remote).usedSuggestions == ["call sam", "send brit the mockup", "update jira"])
    }

    @Test func pinsAddedOnTwoDevicesAreBothKept() {
        let base = state { $0.pins = ["a.md", "b.md"] }
        let local = state { $0.pins = ["a.md", "b.md", "mine.md"] }
        let remote = state { $0.pins = ["a.md", "b.md", "theirs.md"] }
        #expect(merged(base, local: local, remote: remote).pins == ["a.md", "b.md", "mine.md", "theirs.md"])      // mine follows the pin it followed here
    }

    @Test func aPinTakenAwayHereIsGoneAndOneAddedThereStays() {
        let base = state { $0.pins = ["a.md", "b.md", "c.md"] }
        let local = state { $0.pins = ["a.md", "c.md"] }
        let remote = state { $0.pins = ["a.md", "b.md", "c.md", "new.md"] }
        #expect(merged(base, local: local, remote: remote).pins == ["a.md", "c.md", "new.md"])
    }

    @Test func aPinAddedAtTheTopStaysAtTheTop() {
        let base = state { $0.pins = ["a.md"] }
        let local = state { $0.pins = ["today.md", "a.md"] }
        let remote = state { $0.pins = ["a.md", "theirs.md"] }
        #expect(merged(base, local: local, remote: remote).pins == ["today.md", "a.md", "theirs.md"])
    }

    @Test func anAddedPinFollowsThePinThatWasBeforeItHere() {
        let base = state { $0.pins = ["a.md", "b.md", "c.md"] }
        let local = state { $0.pins = ["a.md", "b.md", "mine.md", "c.md"] }
        let remote = state { $0.pins = ["a.md", "c.md", "theirs.md"] }       // b is gone there
        #expect(merged(base, local: local, remote: remote).pins == ["a.md", "mine.md", "c.md", "theirs.md"])
    }

    @Test func aPinBothDevicesAddedIsKeptOnce() {
        let base = state()
        let both = state { $0.pins = ["x.md"] }
        #expect(merged(base, local: both, remote: both).pins == ["x.md"])
        #expect(merged(base, local: both, remote: state { $0.pins = ["y.md", "x.md"] }).pins == ["y.md", "x.md"])
    }

    @Test func pinsReorderedHereAreKeptWhenTheFileDidNotChangeThem() {
        let base = state { $0.pins = ["a.md", "b.md"] }
        let local = state { $0.pins = ["b.md", "a.md"] }
        #expect(merged(base, local: local, remote: base).pins == ["b.md", "a.md"])
    }

    @Test func openedFoldersAreAddedAndTakenAwayOnTopOfTheFiles() {
        let base = state { $0.expandedFolders = ["A", "B"] }
        let local = state { $0.expandedFolders = ["A", "C"] }                    // B closed, C opened
        let remote = state { $0.expandedFolders = ["A", "B", "D"] }              // D opened there
        #expect(merged(base, local: local, remote: remote).expandedFolders == ["A", "C", "D"])
    }

    @Test func eachSortIsWhoeverChangedItAndTheOthersAreTheFiles() {
        let base = state { $0.setSort(.title, forFolder: "A"); $0.setSort(.title, forFolder: "B") }
        let local = state { $0.setSort(.created, forFolder: "A"); $0.setSort(.title, forFolder: "B") }
        let remote = state { $0.setSort(.title, forFolder: "A"); $0.setSort(.modified, forFolder: "B"); $0.setSort(.created, forFolder: "C") }
        let result = merged(base, local: local, remote: remote)
        #expect(result.sort(forFolder: "A") == .created)       // changed here
        #expect(result.sort(forFolder: "B") == .modified)      // changed there
        #expect(result.sort(forFolder: "C") == .created)       // added there
    }

    @Test func aSortGivenUpHereIsGivenUp() {
        let base = state { $0.setSort(.created, forFolder: "A"); $0.setSort(.created, forFolder: "B") }
        var local = base; local.sortByFolder["A"] = nil
        let remote = state { $0.setSort(.created, forFolder: "A"); $0.setSort(.title, forFolder: "B") }
        let result = merged(base, local: local, remote: remote)
        #expect(result.sortByFolder["A"] == nil && result.sortByFolder["B"] == .title)
    }

    @Test func bothChangingTheSameSortIsSettledForTheOneWritingNow() {
        let base = state { $0.setSort(.title, forFolder: "A") }
        let local = state { $0.setSort(.created, forFolder: "A") }
        let remote = state { $0.setSort(.modified, forFolder: "A") }
        #expect(merged(base, local: local, remote: remote).sort(forFolder: "A") == .created)
    }

    @Test func foldsAndFolderOrderAreKeptPerNoteAndPerFolder() {
        let base = state { $0.folds = ["a.md": ["h1"]]; $0.folderOrder = ["": ["X", "Y"]] }
        let local = state { $0.folds = ["a.md": ["h1"], "b.md": ["h2"]]; $0.folderOrder = ["": ["Y", "X"]] }
        let remote = state { $0.folds = ["a.md": ["h1", "h3"]]; $0.folderOrder = ["": ["X", "Y"], "X": ["P", "Q"]] }
        let result = merged(base, local: local, remote: remote)
        #expect(result.folds == ["a.md": ["h1", "h3"], "b.md": ["h2"]])
        #expect(result.folderOrder == ["": ["Y", "X"], "X": ["P", "Q"]])
    }

    @Test func aBlockOneSideOwnsIsTakenWholeFromWhoeverChangedIt() {
        let base = state()
        let local = state { $0.dailyNote.enabled = true; $0.goals.progressNote = "Goals/Progress.md" }
        let remote = state { $0.feed.folder = "Feed2"; $0.granola.meetingsFolder = "Meetings2" }
        let result = merged(base, local: local, remote: remote)
        #expect(result.dailyNote.enabled && result.goals.progressNote == "Goals/Progress.md")
        #expect(result.feed.folder == "Feed2" && result.granola.meetingsFolder == "Meetings2")
    }

    @Test func theNewerVersionNumberIsKept() {
        let base = state()
        #expect(merged(base, local: base, remote: state { $0.version = 2 }).version == 2)
        #expect(merged(base, local: state { $0.version = 3 }, remote: base).version == 3)
    }

    @Test func aWholeDayOfChangesOnBothDevicesKeepsEverything() {
        let base = state { $0.pins = ["a.md"]; $0.expandedFolders = ["A"]; $0.setSort(.title, forFolder: "A") }
        var mac = base
        mac.togglePin("2026/2026-12-18.md"); mac.setExpanded("B", true); mac.dailyNote.enabled = true
        var phone = base
        phone.togglePin("phone.md"); phone.setSort(.created, forFolder: "A"); phone.setFoldedHeadings(["h"], in: "a.md")
        let result = merged(base, local: mac, remote: phone)
        #expect(result.pins == ["a.md", "2026/2026-12-18.md", "phone.md"])
        #expect(result.expandedFolders == ["A", "B"] && result.dailyNote.enabled)
        #expect(result.sort(forFolder: "A") == .created && result.folds == ["a.md": ["h"]])
    }
}
