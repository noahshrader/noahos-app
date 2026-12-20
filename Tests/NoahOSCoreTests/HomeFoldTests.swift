import Testing
import Foundation
@testable import NoahOSCore

/// Which sections of Home are rolled up, kept in the vault's settings so that the devices agree.
@Suite struct HomeFoldTests {
    @Test func aSectionIsRolledUpAndOpenedAgain() {
        var state = VaultState()
        #expect(state.foldedHomeSections.isEmpty)
        state.toggleHomeSection("Habits")
        state.toggleHomeSection("Overview")
        #expect(state.foldedHomeSections == ["Habits", "Overview"])
        state.toggleHomeSection("Habits")
        #expect(state.foldedHomeSections == ["Overview"])
        state.toggleHomeSection("Overview")
        #expect(state.folds.isEmpty)      // nothing rolled up is no entry
    }

    @Test func theSectionsAreTheGoalsNotesFoldedHeadingsAndFollowItWhenItIsRenamed() {
        var state = VaultState()
        state.toggleHomeSection("Habits")
        #expect(state.folds == [state.goals.progressNote: ["Habits"]])
        let old = state.goals.progressNote
        state.renamed(old, to: "Areas/Goals.md")
        #expect(state.goals.progressNote == "Areas/Goals.md" && state.foldedHomeSections == ["Habits"])
    }

    @Test func aSectionRolledUpOnOneDeviceReachesTheOther() {
        let base = VaultState()
        var phone = base
        phone.toggleHomeSection("Habits")
        let merged = VaultState.merged(base: base, local: base, remote: phone)
        #expect(merged.foldedHomeSections == ["Habits"])
    }
}
