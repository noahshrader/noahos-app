import Testing
@testable import NoahOSCore

@Suite struct FolderTrailTests {
    private let parent = SidebarItem.folder("A"), child = SidebarItem.folder("A/B"), grandchild = SidebarItem.folder("A/B/C")

    @Test func aTrailHasNothingToGoBackToUntilAFolderIsOpenedFromAnother() {
        var trail = FolderTrail()
        #expect(trail.previous == nil && trail.goBack() == nil)
        trail.placeChanged(to: parent)
        #expect(trail.previous == nil)
    }

    @Test func backGoesThroughTheFoldersOpenedOneAtATime() {
        var trail = FolderTrail()
        trail.open(from: parent, to: child); trail.placeChanged(to: child)
        trail.open(from: child, to: grandchild); trail.placeChanged(to: grandchild)
        #expect(trail.previous == child)
        #expect(trail.goBack() == child); trail.placeChanged(to: child)
        #expect(trail.previous == parent)      // the trail is kept as the place goes back along it
        #expect(trail.goBack() == parent); trail.placeChanged(to: parent)
        #expect(trail.previous == nil && trail.goBack() == nil)
    }

    @Test func goingBackThenOnToAnotherFolderStartsFromWhereItWent() {
        var trail = FolderTrail()
        trail.open(from: parent, to: child); trail.placeChanged(to: child)
        #expect(trail.goBack() == parent); trail.placeChanged(to: parent)
        trail.open(from: parent, to: .folder("A/D")); trail.placeChanged(to: .folder("A/D"))
        #expect(trail.previous == parent)
    }

    @Test func anyOtherChangeOfPlaceStartsANewTrail() {
        var trail = FolderTrail()
        trail.open(from: parent, to: child); trail.placeChanged(to: child)
        trail.placeChanged(to: .folder("Elsewhere"))      // the sidebar, a link, a search
        #expect(trail.previous == nil)
        trail.open(from: parent, to: child)
        trail.placeChanged(to: .tag("t"))
        #expect(trail == FolderTrail())
    }
}
