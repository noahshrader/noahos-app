import Testing
import Foundation
@testable import NoahOSCore

/// Where the inbox is kept, as the workspace's state holds it.
@Suite struct InboxTests {
    @Test func theInboxIsTheInboxFolderUntilAnotherIsChosen() {
        #expect(WorkspaceState().inbox.folder == "Inbox")
    }

    @Test func theChosenFolderSurvivesTheStateFileAndFollowsAMove() throws {
        var state = WorkspaceState()
        state.inbox.folder = "Areas/Capture"
        let saved = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state))
        #expect(saved.inbox.folder == "Areas/Capture")
        state.movedFolder(from: "Areas", to: "Archive/Areas")
        #expect(state.inbox.folder == "Archive/Areas/Capture")
    }

    @Test func aStateFileWithoutOneOrWithAnUnreadableOneKeepsTheDefault() throws {
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data("{}".utf8)).inbox == InboxSettings())
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"inbox": {"folder": 3}}"#.utf8)).inbox == InboxSettings())
    }

    @Test func theInboxIsTakenWholeFromWhoeverChangedIt() {
        var local = WorkspaceState(), remote = WorkspaceState()
        local.inbox.folder = "Capture"
        remote.feed.folder = "Feed2"
        let result = WorkspaceState.merged(base: WorkspaceState(), local: local, remote: remote)
        #expect(result.inbox.folder == "Capture" && result.feed.folder == "Feed2")
    }
}

@Suite struct InboxPlaceTests {
    private let tree = WorkspaceIndexer.folderTree(counts: ["Areas": 2, "Areas/Capture": 1, "Inbox": 3, "Inbox/Sub": 1, "Projects": 1])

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

    @Test func anInboxThatHasNoNoteYetIsAnEmptyFolderAndTheWorkspacesTopHasNone() {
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
        let workspace = ScratchWorkspace()
        workspace.write("Inbox/a.md")
        let index = WorkspaceIndexer.build(root: workspace.root)
        #expect(SidebarItem.folder("Later").isAvailable(in: index, inbox: settings))
        #expect(!SidebarItem.folder("Elsewhere").isAvailable(in: index, inbox: settings))
        #expect(SidebarItem.folder("Areas/Capture").folderPath == "Areas/Capture" && SidebarItem.tag("x").folderPath == "")
    }
}

@Suite struct InboxProtectionTests {
    private let tree = WorkspaceIndexer.folderTree(counts: ["Areas": 2, "Inbox": 3, "Inbox/Sub": 1, "Projects": 1])

    @Test func theInboxIsOnUntilTurnedOffAndAFileWithoutTheSettingKeepsItOn() throws {
        #expect(InboxSettings().enabled)
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: Data(#"{"inbox": {"folder": "Capture"}}"#.utf8)).inbox.enabled)
        var state = WorkspaceState()
        state.inbox.enabled = false
        #expect(try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(state)).inbox.enabled == false)
    }

    @Test func nothingIsAddedToTheInboxAndItsFolderIsKept() {
        let inbox = InboxSettings()
        #expect(!inbox.allowsAdding(to: "Inbox") && !inbox.allowsAdding(to: "Inbox/Sub") && inbox.allowsAdding(to: "Areas") && inbox.allowsAdding(to: ""))
        #expect(inbox.protects("Inbox") && !inbox.protects("Inbox/Sub") && !inbox.protects("Areas"))      // what is in it is sorted out as anything is
        #expect(inbox.allowsAdding(to: "Inboxes"))                                                            // a name that only begins with it is another folder
    }

    @Test func turnedOffTheInboxIsAnyFolder() {
        var inbox = InboxSettings()
        inbox.enabled = false
        #expect(inbox.place == nil && inbox.allowsAdding(to: "Inbox") && !inbox.protects("Inbox"))
        let (found, others) = tree.separatingInbox(inbox)
        #expect(found == nil && others == tree)
    }

    @Test func nothingIsMovedIntoTheInbox() {
        func paths(_ places: [MoveDestination]) -> [String] { places.flatMap { [$0.path] + paths($0.children) } }
        #expect(paths(tree.destinations(forMoving: "Projects", inbox: InboxSettings()).folders) == ["Areas"])
        #expect(paths(tree.destinations(forMovingNoteIn: "Areas", inbox: InboxSettings()).folders) == ["Projects"])
        var off = InboxSettings()
        off.enabled = false
        #expect(paths(tree.destinations(forMovingNoteIn: "Areas", inbox: off).folders) == ["Inbox", "Inbox/Sub", "Projects"])
    }
}
