import Testing
import Foundation
@testable import NoahOSCore

/// A folder reached from elsewhere is shown in the sidebar's tree.
@Suite struct SidebarExpansionTests {
    @Test func theAncestorsOfAFolderAreTheFoldersItIsInsideOutermostFirst() {
        #expect(FolderPath.ancestors(of: "A/B/C") == ["A", "A/B"])
        #expect(FolderPath.ancestors(of: "A") == [])
        #expect(FolderPath.ancestors(of: "") == [])
    }

    @Test func revealingAFolderOpensTheFoldersAboveItAndNotItself() {
        var state = WorkspaceState()
        state.setExpanded("Other", true)
        state.expandAncestors(of: "A/B/C")
        #expect(state.expandedFolders == ["A", "A/B", "Other"])
        #expect(!state.isExpanded("A/B/C"))
    }

    @Test func revealingAFolderAlreadyShownChangesNothing() {
        var state = WorkspaceState()
        state.setExpanded("A", true)
        let before = state
        state.expandAncestors(of: "A/B")
        #expect(state == before)
        state.expandAncestors(of: "Top")      // at the top level: nothing above it
        #expect(state == before)
    }
}
