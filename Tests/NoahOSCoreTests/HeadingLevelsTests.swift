import Testing
@testable import NoahOSCore

@Suite struct HeadingLevelsTests {
    @Test func threeLevelsAreOfferedAndNamedForWhatTheyAre() {
        #expect(HeadingLevels.offered == [3, 4, 5])
        #expect(HeadingLevels.offered.map(HeadingLevels.name(of:)) == ["Heading", "Subheading", "Sub-subheading"])
    }

    @Test func aLevelThatIsNotOfferedIsStillNamed() {
        #expect(HeadingLevels.name(of: 2) == "Heading 2")
    }

    @Test func anyLevelGoesToTheNearestOneOffered() {
        #expect((1...6).map(HeadingLevels.nearest(to:)) == [3, 3, 3, 4, 5, 5])
        #expect(HeadingLevels.offered.contains(HeadingLevels.label))
    }
}
