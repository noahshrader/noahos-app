import Testing
import CoreGraphics
@testable import NoahOSCore

@Suite struct TypographyTests {
    @Test func bodyIsTheBase() {
        #expect(Typography().size(.body) == 15)
        #expect(Typography(base: 17).size(.body) == 17)
    }

    @Test func headingsGetSmallerWithTheirLevelAndStayAboveBody() {
        let t = Typography()
        let sizes = (1...6).map { t.size(.heading($0)) }
        #expect(sizes == sizes.sorted(by: >))
        #expect(sizes[0] > sizes[1] && sizes[1] > sizes[2] && sizes[2] > sizes[3])
        #expect(sizes.allSatisfy { $0 >= t.size(.body) * 0.9 })
    }

    @Test func theNoteTitleIsTheBiggestHeadingAndLevelFiveIsBody() {
        for base in [11.0, 15, 20] {
            let t = Typography(base: CGFloat(base))
            #expect(t.size(.noteTitle) == t.size(.heading(1)) && t.lineHeight(.noteTitle) == t.lineHeight(.heading(1)))
            #expect(t.size(.heading(5)) == t.size(.body) && t.weight(.heading(5)) == .bold)
            #expect(t.size(.noteTitle) >= (1...6).map { t.size(.heading($0)) }.max()!)
        }
    }

    @Test func theSubtextIsTheNextSizeDownFromTheBody() {
        for base in [11.0, 15, 20] {
            let t = Typography(base: CGFloat(base))
            #expect(t.size(.subtext) < t.size(.body) && t.size(.subtext) > t.size(.listDetail) && t.weight(.subtext) == .regular)
        }
    }

    @Test func thePageTitleIsTheNextSizeUpFromTheBiggestHeading() {
        for base in [11.0, 15, 20] {
            let t = Typography(base: CGFloat(base))
            #expect(t.size(.pageTitle) > t.size(.heading(1)) && t.weight(.pageTitle) == .bold)
        }
    }

    @Test func aHeadingHasRoomAboveAndALittleBelowThatGrowWithTheTypeAndStayInOrder() {
        for base in [11.0, 15, 17, 24] {
            let t = Typography(base: CGFloat(base))
            for level in 1...6 {
                #expect(t.spaceAfter(heading: level) > 0)
                #expect(t.spaceAfter(heading: level) < t.spaceBefore(heading: level))   // it still belongs to what follows
            }
            let before = (1...6).map { t.spaceBefore(heading: $0) }
            #expect(before == before.sorted(by: >))
            #expect(t.spaceBefore(heading: 1) > t.spaceBefore(heading: 6))
        }
    }

    @Test func theRoomBetweenBlocksIsTheNotesOwn() {
        for base in [11.0, 15, 17, 24] {
            let t = Typography(base: CGFloat(base))
            #expect(t.gap(from: .item, to: .item) == 0)      // the items of a list are set close
            #expect(t.gap(from: .text, to: .heading(4)) == t.spaceBefore(heading: 4))
            #expect(t.gap(from: .item, to: .heading(5)) == t.spaceBefore(heading: 5))
            #expect(t.gap(from: .heading(4), to: .item) == t.spaceAfter(heading: 4))
            #expect(t.gap(from: .heading(4), to: .other) == t.spaceAfter(heading: 4))
            #expect(t.gap(from: .heading(3), to: .heading(4)) == max(t.spaceAfter(heading: 3), t.spaceBefore(heading: 4)))      // margins meet: the larger, not both
            #expect(t.room(between: .heading(3), and: .heading(4)) == t.gap(from: .heading(3), to: .heading(4)) && t.room(between: nil, and: nil) == 0)
            #expect(t.room(between: nil, and: .table) == t.tableRoom && t.room(between: .table, and: nil) == t.tableRoom)      // a table's own room above and below
            #expect(t.room(between: .heading(3), and: .table) == max(t.spaceAfter(heading: 3), t.tableRoom))      // margins meet over a table too
            #expect(t.gap(from: .text, to: .item) == t.lineHeight(.body) / 2)      // a blank line's worth
            #expect(t.gap(from: .other, to: .text) == t.lineHeight(.body) / 2)
        }
    }

    /// The workspace's name at the top of the sidebar is the text's typeface in either theme, never the headings' serif, and is the size the system's title 2 was.
    @Test func theSidebarTitleIsInTheSansAndAsBigAsTheSystemTitleWas() {
        for theme in [Theme.standard, .noahShrader] {
            let t = Typography(theme: theme)
            #expect(t.voice(.sidebarTitle) == .body)
            #expect(t.size(.sidebarTitle) == 17 && t.weight(.sidebarTitle) == .semibold)
        }
    }

    @Test func largerTypeGetsTighterLeading() {
        let t = Typography()
        func ratio(_ role: Typography.Role) -> CGFloat { t.lineHeight(role) / t.size(role) }
        #expect(ratio(.heading(1)) < ratio(.heading(3)) && ratio(.heading(3)) < ratio(.body))
    }

    @Test func anOrderedItemsTextStartsWhereABulletsDoesUnlessItsNumberIsTooWide() {
        for base in [11.0, 15, 20, 24] {
            let t = Typography(base: CGFloat(base))
            #expect(t.orderedTextOffset(numberWidth: t.size(.body) * 0.8) == t.listColumn)   // a single digit and its full stop, in most digits' width
            #expect(t.orderedTextOffset(numberWidth: t.listColumn) > t.listColumn)   // `10.` and longer push the text
            #expect(t.numberInset > 0 && t.numberInset < t.bulletInset && t.bulletInset > 0 && t.bulletInset + t.bulletDiameter <= t.listColumn)
        }
    }

    @Test func listTextIsSmallerThanBodyAndTheTitleOutranksItsDetail() {
        let t = Typography()
        #expect(t.size(.listTitle) < t.size(.body))
        #expect(t.size(.listDetail) < t.size(.listTitle) && t.size(.dayLabel) < t.size(.listDetail))
        #expect(t.size(.cardTitle) < t.size(.subtext) && t.size(.subtext) < t.size(.body))      // a Home card's title, a step under the line that says more
        #expect(t.weight(.listTitle) == .semibold && t.weight(.listDetail) == .regular)
    }

    @Test func aThemeChangesTheTypefacesAndOnlyTheHeadingsSizes() {
        let standard = Typography(base: 17), themed = Typography(base: 17, theme: .noahShrader)
        for role in [Typography.Role.body, .code, .listTitle, .listDetail, .taskTitle] {
            #expect(standard.size(role) == themed.size(role) && standard.lineHeight(role) == themed.lineHeight(role))
        }
        for role in [Typography.Role.heading(1), .heading(3), .heading(5), .heading(6), .noteTitle, .pageTitle] {
            #expect(themed.size(role) > standard.size(role) && themed.lineHeight(role) > standard.lineHeight(role))      // slightly: under a fifth bigger
            #expect(themed.size(role) < standard.size(role) * 1.2)
        }
        #expect(themed.size(.noteTitle) == themed.size(.heading(1)))
        for level in 1..<6 { #expect(themed.size(.heading(level)) > themed.size(.heading(level + 1)) || level == 5) }      // the levels stay in order
        #expect(themed.voice(.heading(3)) == .heading && themed.voice(.noteTitle) == .heading && themed.voice(.pageTitle) == .heading)
        #expect(themed.voice(.dayNumber) == .body && themed.size(.dayNumber) == standard.size(.dayNumber))      // the planner's day numbers are figures in the text's typeface, at the scale's size
        #expect(standard.size(.dayNumber) == standard.size(.heading(5)) && standard.weight(.dayNumber) == standard.weight(.heading(5)))
        #expect(themed.voice(.body) == .body && themed.voice(.listTitle) == .body && themed.voice(.taskTitle) == .body && themed.voice(.codeBlock) == .code)
        #expect(Typography() != Typography(theme: .noahShrader))      // a window is laid out again when the theme changes
    }

    @Test func everythingScalesWithTheBase() {
        let small = Typography(base: 12), big = Typography(base: 24)
        for role in [Typography.Role.body, .heading(1), .heading(4), .code, .listTitle, .listDetail, .noteTitle] {
            #expect(big.size(role) > small.size(role))
            #expect(big.lineHeight(role) > small.lineHeight(role))
        }
        #expect(big.listColumn > small.listColumn && big.checkboxSide > small.checkboxSide)
    }

    @Test func theBaseStaysInRange() {
        #expect(Typography(base: 2).base == Typography.baseRange.lowerBound)
        #expect(Typography(base: 200).base == Typography.baseRange.upperBound)
    }

    @Test func linesFitTheirText() {
        for base in stride(from: 11.0, through: 24.0, by: 1) {
            let t = Typography(base: CGFloat(base))
            for role in [Typography.Role.body, .heading(1), .heading(6), .code, .listTitle, .noteTitle] { #expect(t.lineHeight(role) >= t.size(role)) }
        }
    }

    @Test func onlyTheBrandThemeSetsQuotesInSerif() {
        #expect(Theme.noahShrader.setsQuotesInSerif)
        #expect(!Theme.standard.setsQuotesInSerif)
    }

    @Test func onlyTheBrandThemeHasPaper() {
        #expect(Theme.noahShrader.hasPaper)
        #expect(!Theme.standard.hasPaper)
        #expect(Theme.noahShrader.ink == AccentChoice.RGB(0x454541))      // the site's ink
        #expect(Theme.standard.ink == nil)      // the system's text
    }
}
