import Testing
import Foundation
@testable import NoahOSCore

/// The merge of a note's text (invented notes). A clean merge keeps both sides' changes; anything it cannot tell apart is a conflict.
@Suite struct TextMergeTests {
    private func merged(_ base: String, _ mine: String, _ theirs: String) -> String? {
        if case .merged(let text) = TextMerge.merge(base: base, mine: mine, theirs: theirs) { return text }
        return nil
    }

    private let habits = "# Habits\n- [ ] Diet\n- [ ] Exercise\n- [ ] Reading\n- [ ] Sleep\n\n## Notes\nSlow start.\n"

    @Test func aToggleOnOneSideAndALineAddedAtTheEndOnTheOtherBothStand() {
        let mine = habits.replacingOccurrences(of: "- [ ] Diet", with: "- [x] Diet")
        let theirs = habits + "Evening walk.\n"
        #expect(merged(habits, mine, theirs) == mine + "Evening walk.\n")
        #expect(merged(habits, theirs, mine) == mine + "Evening walk.\n")       // and whichever side is which
    }

    @Test func changesToLinesNextToEachOtherBothStand() {
        let mine = habits.replacingOccurrences(of: "- [ ] Exercise", with: "- [x] Exercise")
        let theirs = habits.replacingOccurrences(of: "- [ ] Reading", with: "- [x] Reading")
        #expect(merged(habits, mine, theirs) == habits.replacingOccurrences(of: "- [ ] Exercise", with: "- [x] Exercise").replacingOccurrences(of: "- [ ] Reading", with: "- [x] Reading"))
    }

    @Test func theSameLineChangedTwoWaysIsAConflict() {
        let mine = habits.replacingOccurrences(of: "Slow start.", with: "Good start.")
        let theirs = habits.replacingOccurrences(of: "Slow start.", with: "Late start.")
        #expect(merged(habits, mine, theirs) == nil)
        #expect(TextMerge.merge(base: habits, mine: mine, theirs: theirs) == .conflict)
    }

    @Test func theSameChangeOnBothSidesIsMadeOnce() {
        let both = habits.replacingOccurrences(of: "Slow start.", with: "Good start.")
        let mine = both.replacingOccurrences(of: "- [ ] Diet", with: "- [x] Diet")
        #expect(merged(habits, mine, both) == mine)
        let added = habits + "More.\n"
        #expect(merged(habits, added + "Mine.\n", added + "Theirs.\n") == nil)
        #expect(merged(habits, added, added) == added)
    }

    @Test func linesAddedAtTheSamePlaceConflictUnlessTheyAreTheSame() {
        let at = "- [ ] Sleep\n"
        #expect(merged(habits, habits.replacingOccurrences(of: at, with: at + "- [ ] Water\n"), habits.replacingOccurrences(of: at, with: at + "- [ ] Stretch\n")) == nil)
        let same = habits.replacingOccurrences(of: at, with: at + "- [ ] Water\n")
        #expect(merged(habits, same, same.replacingOccurrences(of: "Slow start.", with: "Fine.")) == same.replacingOccurrences(of: "Slow start.", with: "Fine."))
    }

    @Test func linesAddedInsideARangeTheOtherSideReplacedConflict() {
        let mine = habits.replacingOccurrences(of: "- [ ] Exercise\n- [ ] Reading\n", with: "- [ ] Run\n")
        let theirs = habits.replacingOccurrences(of: "- [ ] Exercise\n", with: "- [ ] Exercise\n- [ ] Stretch\n")
        #expect(merged(habits, mine, theirs) == nil)
    }

    @Test func aLineAddedRightAfterAChangedLineGoesAfterIt() {
        let mine = habits.replacingOccurrences(of: "Slow start.", with: "Good start.")
        let theirs = habits + "Evening walk.\n"
        #expect(merged(habits, mine, theirs) == "# Habits\n- [ ] Diet\n- [ ] Exercise\n- [ ] Reading\n- [ ] Sleep\n\n## Notes\nGood start.\nEvening walk.\n")
    }

    @Test func aDeletionAndAnEditElsewhereBothStand() {
        let mine = habits.replacingOccurrences(of: "- [ ] Reading\n", with: "")
        let theirs = habits.replacingOccurrences(of: "Slow start.", with: "Fine.")
        #expect(merged(habits, mine, theirs) == "# Habits\n- [ ] Diet\n- [ ] Exercise\n- [ ] Sleep\n\n## Notes\nFine.\n")
    }

    @Test func aDeletionAndAnEditOfTheSameLineConflict() {
        let mine = habits.replacingOccurrences(of: "- [ ] Reading\n", with: "")
        let theirs = habits.replacingOccurrences(of: "- [ ] Reading", with: "- [x] Reading")
        #expect(merged(habits, mine, theirs) == nil)
    }

    @Test func aSideThatChangedNothingTakesTheOthersText() {
        let theirs = habits + "More.\n"
        #expect(merged(habits, habits, theirs) == theirs)
        #expect(merged(habits, theirs, habits) == theirs)
        #expect(merged("", "A\n", "") == "A\n")
        #expect(merged("", "A\n", "B\n") == nil)
    }

    @Test func aLastLineWithNoLineEndingIsADifferentLineFromTheSameWordsWithOne() {
        let base = "One\nTwo\nThree"
        #expect(merged(base, "One!\nTwo\nThree", "One\nTwo\nThree\nFour") == "One!\nTwo\nThree\nFour")
        #expect(merged(base, "One\nTwo\nThree!", "One\nTwo\nThree\nFour") == nil)      // both changed the last line
    }

    @Test func textIsComparedAsBytesSoANormalisationChangeIsAChange() {
        let composed = "caf\u{E9}\nplain\n", decomposed = "cafe\u{301}\nplain\n"
        #expect(composed == decomposed)                      // equal as Swift strings
        #expect(merged(composed, decomposed, composed + "more\n")?.utf8.elementsEqual((decomposed + "more\n").utf8) == true)
    }

    @Test func aBlankLinesAndRepeatedLinesDoNotConfuseIt() {
        let base = "A\n\nB\n\nC\n\nD\n"
        #expect(merged(base, "A!\n\nB\n\nC\n\nD\n", "A\n\nB\n\nC\n\nD!\n") == "A!\n\nB\n\nC\n\nD!\n")
    }

    @Test func aBigNoteIsMergedQuicklyWhenTheChangesAreFarApart() {
        let base = (1...6000).map { "Line number \($0) of a long note\n" }.joined()
        let mine = base.replacingOccurrences(of: "Line number 10 of", with: "Line number ten of")
        let theirs = base.replacingOccurrences(of: "Line number 5990 of", with: "Line number 5990! of")
        let start = Date()
        #expect(merged(base, mine, theirs) == mine.replacingOccurrences(of: "Line number 5990 of", with: "Line number 5990! of"))
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func aRewriteTooLargeToCompareIsAConflictNotAGuess() {
        let base = (1...3000).map { "Line \($0)\n" }.joined()
        let rewritten = (1...3000).map { "Changed \($0)\n" }.joined()
        #expect(merged(base, rewritten, base + "More.\n") == nil)
    }

    @Test func anOffsetFollowsTheLinesAddedOrTakenAwayAboveIt() {
        let old = "one\ntwo\nthree\nfour\n"
        #expect(TextMerge.offset(4, from: old, to: "zero\n" + old) == 9)                        // the start of "two", a line later
        #expect(TextMerge.offset(6, from: old, to: "zero\n" + old) == 11)                       // and inside it
        #expect(TextMerge.offset(4, from: old, to: "two\nthree\nfour\n") == 0)                   // "one" is gone: where "two" now starts
        #expect(TextMerge.offset(8, from: old, to: old.replacingOccurrences(of: "four", with: "4\n5")) == 8)
        #expect(TextMerge.offset(old.utf16.count, from: old, to: old + "five\n") == old.utf16.count + 5)   // the end stays the end
    }

    @Test func anOffsetInALineThatWasReplacedGoesToWhereItsReplacementStarts() {
        let old = "one\ntwo\nthree\n"
        #expect(TextMerge.offset(5, from: old, to: "one\nTWO!\nthree\n") == 4)
        #expect(TextMerge.offset(6, from: "caf\u{E9}\nb\n", to: "caf\u{E9}\nb\nc\n") == 6)    // in UTF-16 units
    }

    @Test func regionsShowWhatEachSideChangedPlaceByPlace() throws {
        let mine = habits.replacingOccurrences(of: "- [ ] Diet", with: "- [x] Diet").replacingOccurrences(of: "Slow start.", with: "Good start.")
        let theirs = habits.replacingOccurrences(of: "Slow start.", with: "Late start.").replacingOccurrences(of: "- [ ] Sleep\n", with: "- [ ] Sleep\n- [ ] Water\n")
        let regions = try #require(TextMerge.regions(base: habits, mine: mine, theirs: theirs))
        #expect(regions.map(\.kind) == [.mine, .theirs, .conflict])
        #expect(regions.map(\.line) == [2, 6, 8])
        #expect(regions[0].base == ["- [ ] Diet"] && regions[0].mine == ["- [x] Diet"] && regions[0].theirs == ["- [ ] Diet"])
        #expect(regions[1].base.isEmpty && regions[1].mine.isEmpty && regions[1].theirs == ["- [ ] Water"])
        #expect(regions[2].base == ["Slow start."] && regions[2].mine == ["Good start."] && regions[2].theirs == ["Late start."])
    }

    @Test func theSameChangeOnBothSidesIsARegionOfItsOwnKind() throws {
        let both = habits.replacingOccurrences(of: "Slow start.", with: "Good start.")
        let regions = try #require(TextMerge.regions(base: habits, mine: both, theirs: both))
        #expect(regions.map(\.kind) == [.same] && regions[0].mine == regions[0].theirs)
    }

    @Test func aPlaceThatSeveralChangesShareIsOneRegion() throws {
        let base = "A\nB\nC\nD\nE\n"
        let regions = try #require(TextMerge.regions(base: base, mine: "A\nB!\nC\nD\nE\n", theirs: "A\nB?\nC?\nD\nE\n"))
        #expect(regions.count == 1 && regions[0].kind == .conflict && regions[0].line == 2)
        #expect(regions[0].base == ["B", "C"] && regions[0].mine == ["B!", "C"] && regions[0].theirs == ["B?", "C?"])
    }

    @Test func aTooLargeRewriteHasNoRegions() {
        let base = (1...3000).map { "Line \($0)\n" }.joined()
        #expect(TextMerge.regions(base: base, mine: (1...3000).map { "Changed \($0)\n" }.joined(), theirs: base) == nil)
    }

    @Test func mergeConflictsExactlyWhenARegionDoes() {
        var seed: UInt64 = 11
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        func edit(_ lines: [String], _ tag: String) -> [String] {
            var lines = lines
            for _ in 0..<(1 + next(3)) where !lines.isEmpty {
                let i = next(lines.count)
                switch next(3) {
                case 0: lines[i] = "\(tag) \(i)"
                case 1: lines.remove(at: i)
                default: lines.insert("\(tag) new \(i)", at: i)
                }
            }
            return lines
        }
        func text(_ lines: [String]) -> String { lines.map { $0 + "\n" }.joined() }
        for _ in 0..<300 {
            let base = (0..<12).map { "line \($0)" }
            let mine = text(edit(base, "mine")), theirs = text(edit(base, "theirs"))
            guard let regions = TextMerge.regions(base: text(base), mine: mine, theirs: theirs) else { continue }
            let conflicts = regions.contains { $0.kind == .conflict }
            #expect((TextMerge.merge(base: text(base), mine: mine, theirs: theirs) == .conflict) == conflicts)
        }
    }

    @Test func manyRandomEditsOnSeparateLinesAreAllKeptWhicheverSideTheyAreOn() {
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        func text(_ lines: [String]) -> String { lines.map { $0 + "\n" }.joined() }
        for _ in 0..<200 {
            let base = (0..<40).map { "line \($0)" }
            var mine = base, theirs = base
            for i in Set((0..<(1 + next(6))).map { _ in next(40) }) {     // each line changed on one side only
                if next(2) == 0 { mine[i] = "mine \(i)" } else { theirs[i] = "theirs \(i)" }
            }
            let want = text((0..<40).map { mine[$0] != base[$0] ? mine[$0] : theirs[$0] })
            #expect(merged(text(base), text(mine), text(theirs)) == want)
            #expect(merged(text(base), text(theirs), text(mine)) == want)
        }
    }
}
