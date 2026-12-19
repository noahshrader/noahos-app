import Testing
import Foundation
@testable import NoahOSCore

/// Where the inbox is kept, as the vault's state holds it.
@Suite struct InboxTests {
    @Test func theInboxIsTheInboxFolderUntilAnotherIsChosen() {
        #expect(VaultState().inbox.folder == "Inbox")
    }

    @Test func theChosenFolderSurvivesTheStateFileAndFollowsAMove() throws {
        var state = VaultState()
        state.inbox.folder = "Areas/Capture"
        let saved = try JSONDecoder().decode(VaultState.self, from: JSONEncoder().encode(state))
        #expect(saved.inbox.folder == "Areas/Capture")
        state.movedFolder(from: "Areas", to: "Archive/Areas")
        #expect(state.inbox.folder == "Archive/Areas/Capture")
    }

    @Test func aStateFileWithoutOneOrWithAnUnreadableOneKeepsTheDefault() throws {
        #expect(try JSONDecoder().decode(VaultState.self, from: Data("{}".utf8)).inbox == InboxSettings())
        #expect(try JSONDecoder().decode(VaultState.self, from: Data(#"{"inbox": {"folder": 3}}"#.utf8)).inbox == InboxSettings())
    }

    @Test func theInboxIsTakenWholeFromWhoeverChangedIt() {
        var local = VaultState(), remote = VaultState()
        local.inbox.folder = "Capture"
        remote.feed.folder = "Feed2"
        let result = VaultState.merged(base: VaultState(), local: local, remote: remote)
        #expect(result.inbox.folder == "Capture" && result.feed.folder == "Feed2")
    }
}
