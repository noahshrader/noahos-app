import Testing
import Foundation
@testable import NoahOSCore

@Suite struct LastPlaceTests {
    private func defaults() -> UserDefaults {
        let name = "LastPlaceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func aPlaceIsRememberedForEachWorkspaceSeparately() {
        let defaults = defaults()
        let a = URL(fileURLWithPath: "/tmp/workspace-a"), b = URL(fileURLWithPath: "/tmp/workspace-b")
        #expect(LastPlace.load(for: a, from: defaults) == nil)
        LastPlace(sidebar: .folder("Projects/Alpha"), note: "Projects/Alpha/Plan.md").save(for: a, to: defaults)
        LastPlace(sidebar: .tag("idea"), note: nil).save(for: b, to: defaults)
        #expect(LastPlace.load(for: a, from: defaults) == LastPlace(sidebar: .folder("Projects/Alpha"), note: "Projects/Alpha/Plan.md"))
        #expect(LastPlace.load(for: b, from: defaults) == LastPlace(sidebar: .tag("idea"), note: nil))
    }

    @Test func theNotesOpenInWindowsAreRememberedByTheirTokens() {
        let defaults = defaults(), root = URL(fileURLWithPath: "/tmp/workspace")
        let a = UUID(), b = UUID()
        let place = LastPlace(sidebar: .folder("Notes"), note: nil, windows: [a: "Notes/A.md", b: "Notes/B.md"])
        place.save(for: root, to: defaults)
        #expect(LastPlace.load(for: root, from: defaults) == place)
    }

    @Test func aPlaceKeptBeforeWindowsWereRememberedHasNone() throws {
        let kept = Data(#"{"sidebar":{"folder":{"_0":"Notes"}},"note":"Notes/A.md"}"#.utf8)
        let place = try JSONDecoder().decode(LastPlace.self, from: kept)
        #expect(place.note == "Notes/A.md" && place.windows.isEmpty)
    }

    @Test func nothingChosenIsRememberedAsNothingChosen() {
        let defaults = defaults(), root = URL(fileURLWithPath: "/tmp/workspace")
        LastPlace(sidebar: nil, note: nil).save(for: root, to: defaults)
        #expect(LastPlace.load(for: root, from: defaults) == LastPlace(sidebar: nil, note: nil))
    }

    @Test func aPlaceIsAvailableOnlyIfTheWorkspaceStillHasIt() {
        let v = ScratchWorkspace()
        v.write("Projects/Alpha/Plan.md", "#idea")
        v.write("Top.md", "")
        let index = WorkspaceIndexer.build(root: v.root)
        #expect(SidebarItem.folder("Projects").isAvailable(in: index, inbox: InboxSettings()) && SidebarItem.folder("Projects/Alpha").isAvailable(in: index, inbox: InboxSettings()))
        #expect(!SidebarItem.folder("Gone").isAvailable(in: index, inbox: InboxSettings()))
        #expect(SidebarItem.tag("idea").isAvailable(in: index, inbox: InboxSettings()) && !SidebarItem.tag("other").isAvailable(in: index, inbox: InboxSettings()))
        #expect(!SidebarItem.allNotes.isAvailable(in: index, inbox: InboxSettings()))                        // a workspace with folders does not offer it
        #expect(SidebarItem.allNotes.isAvailable(in: WorkspaceIndexer.listing(of: []), inbox: InboxSettings()))
    }
}
