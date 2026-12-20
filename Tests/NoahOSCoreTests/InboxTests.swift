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

@Suite struct InboxPlaceTests {
    private let tree = VaultIndexer.folderTree(counts: ["Areas": 2, "Areas/Capture": 1, "Inbox": 3, "Inbox/Sub": 1, "Projects": 1])

    @Test func theInboxIsTakenOutOfTheTreeWithTheFoldersInIt() {
        let (inbox, others) = tree.separatingInbox(InboxSettings())
        #expect(inbox?.id == "Inbox" && inbox?.count == 3 && inbox?.children?.map(\.id) == ["Inbox/Sub"])
        #expect(others.map(\.id) == ["Areas", "Projects"])
    }

    @Test func aNestedInboxIsTakenOutOfItsParent() {
        var settings = InboxSettings()
        settings.folder = "Areas/Capture"
        let (inbox, others) = tree.separatingInbox(settings)
        #expect(inbox?.id == "Areas/Capture" && inbox?.name == "Capture")
        #expect(others.map(\.id) == ["Areas", "Inbox", "Projects"] && others[0].children == nil)       // a parent left with no folders is a leaf
    }

    @Test func anInboxThatHasNoNoteYetIsAnEmptyFolderAndTheVaultsTopHasNone() {
        var settings = InboxSettings()
        settings.folder = "Later"
        let (inbox, others) = tree.separatingInbox(settings)
        #expect(inbox == FolderNode(id: "Later", name: "Later", children: nil, count: 0) && others == tree)
        settings.folder = ""
        #expect(tree.separatingInbox(settings).inbox == nil && settings.place == nil)
    }

    @Test func theInboxIsAPlaceTheSidebarCanBeOnBeforeItExists() {
        var settings = InboxSettings()
        settings.folder = "Later"
        let vault = ScratchVault()
        vault.write("Inbox/a.md")
        let index = VaultIndexer.build(root: vault.root)
        #expect(SidebarItem.folder("Later").isAvailable(in: index, inbox: settings))
        #expect(!SidebarItem.folder("Elsewhere").isAvailable(in: index, inbox: settings))
        #expect(SidebarItem.folder("Areas/Capture").folderPath == "Areas/Capture" && SidebarItem.tag("x").folderPath == "")
    }
}
