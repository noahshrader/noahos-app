import Testing
import Foundation
@testable import NoahOSCore

/// Which sections of the Progress view are rolled up, kept in the vault's settings so that the devices agree.
@Suite struct ProgressFoldTests {
    @Test func aSectionIsRolledUpAndOpenedAgain() {
        var state = VaultState()
        #expect(state.foldedProgressSections.isEmpty)
        state.toggleProgressSection("Habits")
        state.toggleProgressSection("Overview")
        #expect(state.foldedProgressSections == ["Habits", "Overview"])
        state.toggleProgressSection("Habits")
        #expect(state.foldedProgressSections == ["Overview"])
        state.toggleProgressSection("Overview")
        #expect(state.folds.isEmpty)      // nothing rolled up is no entry
    }

    @Test func theSectionsAreTheGoalsNotesFoldedHeadingsAndFollowItWhenItIsRenamed() {
        var state = VaultState()
        state.toggleProgressSection("Habits")
        #expect(state.folds == [state.goals.progressNote: ["Habits"]])
        let old = state.goals.progressNote
        state.renamed(old, to: "Areas/Goals.md")
        #expect(state.goals.progressNote == "Areas/Goals.md" && state.foldedProgressSections == ["Habits"])
    }

    @Test func aSectionRolledUpOnOneDeviceReachesTheOther() {
        let base = VaultState()
        var phone = base
        phone.toggleProgressSection("Habits")
        let merged = VaultState.merged(base: base, local: base, remote: phone)
        #expect(merged.foldedProgressSections == ["Habits"])
    }
}
