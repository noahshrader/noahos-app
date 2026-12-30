import Testing
import Foundation
@testable import NoahOSCore

/// The lists of places: the order they are in, and that one is made again only when what it is made from has changed.
@Suite struct NoteListCacheTests {
    private func note(_ path: String, modified: Double = 1_800_000_000, title: String? = nil) -> NoteRecord {
        var n = NoteRecord.stub(path)
        n = NoteRecord(id: n.id, title: title ?? n.title, folder: n.folder, modified: Date(timeIntervalSince1970: modified), created: Date(timeIntervalSince1970: modified - 100),
                       byteCount: 1, tags: [], contentSkipped: false)
        return n
    }

    private func index(_ notes: [NoteRecord]) -> WorkspaceIndex {
        var index = WorkspaceIndex()
        index.notes = notes
        index.notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        return index
    }

    // MARK: Date sections

    /// The sections as they were worked out for each note on its own, with a calendar and a format for every one.
    private func oldTitle(for date: Date, now: Date, calendar cal: Calendar) -> String {
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days > 1 && days < 7 { return "Previous 7 Days" }
        if days >= 7 && days < 30 { return "Previous 30 Days" }
        let style = Date.FormatStyle(locale: .current, calendar: cal, timeZone: cal.timeZone)
        if cal.component(.year, from: date) == cal.component(.year, from: now) { return date.formatted(style.month(.wide)) }
        return date.formatted(style.month(.wide).year())
    }

    @Test func dateSectionsAreTheOnesWorkedOutNoteByNote() {
        // across a change of clocks, where a day is 23 or 25 hours, and at the edges of each section
        for zone in ["America/New_York", "Europe/London", "Pacific/Auckland", "UTC"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            for now in [Date(timeIntervalSince1970: 1_800_000_000), Date(timeIntervalSince1970: 1_793_000_000), Date(timeIntervalSince1970: 1_773_000_000)] {
                var buckets = DateBuckets(now: now, calendar: cal)
                for hours in stride(from: -48, through: 24 * 420, by: 7) {
                    let date = now.addingTimeInterval(-Double(hours) * 3600)
                    #expect(buckets.title(for: date) == oldTitle(for: date, now: now, calendar: cal), "\(zone) \(hours) hours before \(now)")
                }
            }
        }
    }

    // MARK: Title order

    @Test func ranksFollowNaturalOrderAndTiesShareOne() {
        let titles = ["Note 10", "note 1", "Note 2", "Zed", "alpha", "Note 2", "Ünder"]
        let ranks = TitleOrder().ranks(of: titles)
        let byRank = titles.indices.sorted { (ranks[$0], $0) < (ranks[$1], $1) }.map { titles[$0] }
        #expect(byRank == titles.sorted(by: naturalOrder))
        #expect(ranks[2] == ranks[5])                       // the two "Note 2"
        #expect(Set(ranks).count == 6)
    }

    @Test func theOrderOfTheSameTitlesIsKeptAndOfOthersIsMadeAgain() {
        let order = TitleOrder()
        #expect(order.ranks(of: ["b", "a"]) == [1, 0])
        #expect(order.ranks(of: ["b", "a"]) == [1, 0])
        #expect(order.ranks(of: ["a", "b", "c"]) == [0, 1, 2])
    }

    @Test func aTitleListRunsEitherWayAndTiesKeepTheOrderTheyCameIn() {
        let notes = [note("x/B.md", title: "b"), note("y/A.md", title: "a"), note("z/B.md", title: "b"), note("w/C.md", title: "c")]
        let order = TitleOrder()
        #expect(NoteListing.groups(notes, sort: .title, pinned: [], titles: order).flatMap(\.notes).map(\.id) == ["y/A.md", "x/B.md", "z/B.md", "w/C.md"])
        #expect(NoteListing.groups(notes, sort: .titleDescending, pinned: [], titles: order).flatMap(\.notes).map(\.id) == ["w/C.md", "x/B.md", "z/B.md", "y/A.md"])
        #expect(NoteListing.groups(notes, sort: .titleDescending, pinned: ["y/A.md"], titles: order).map { $0.notes.map(\.id) } == [["y/A.md"], ["w/C.md", "x/B.md", "z/B.md"]])
    }

    // MARK: Made again only when it has changed

    @Test func aListIsMadeOnceForTheSameInputs() {
        let cache = NoteListCache(), idx = index([note("A/a.md"), note("A/b.md", modified: 1_700_000_000)]), state = WorkspaceState()
        let first = cache.groups(in: idx, place: .folder("A"), state: state)
        #expect(cache.groups(in: idx, place: .folder("A"), state: state) == first && cache.madeCount == 1)
        #expect(cache.groups(in: idx, place: .allNotes, state: state).flatMap(\.notes).count == 2 && cache.madeCount == 2)      // another place has its own
        #expect(cache.groups(in: idx, place: .folder("A"), state: state) == first && cache.madeCount == 2)      // and the first is still there
    }

    @Test func aSettingTheListDoesNotReadDoesNotMakeItAgain() {
        let cache = NoteListCache(), idx = index([note("A/a.md"), note("A/b.md")])
        var state = WorkspaceState()
        _ = cache.groups(in: idx, place: .folder("A"), state: state)
        state.setExpanded("A", true)
        state.setSort(.title, forFolder: "B")                    // another folder's
        state.setFoldedHeadings(["2|One|0"], in: "A/a.md")
        _ = cache.groups(in: idx, place: .folder("A"), state: state)
        #expect(cache.madeCount == 1)
    }

    @Test func whatTheListIsMadeOfMakesItAgain() {
        let cache = NoteListCache(), idx = index([note("A/a.md"), note("A/b.md", modified: 1_700_000_000)])
        var state = WorkspaceState()
        _ = cache.groups(in: idx, place: .folder("A"), state: state)
        state.pins = ["A/b.md"]
        let pinned = cache.groups(in: idx, place: .folder("A"), state: state)
        #expect(cache.madeCount == 2 && pinned.map(\.title) == ["Pinned", "Notes"])
        state.setSort(.title, forFolder: "A")
        #expect(cache.groups(in: idx, place: .folder("A"), state: state).flatMap(\.notes).count == 2 && cache.madeCount == 3)
        let changed = index([note("A/a.md", modified: 1_800_000_500), note("A/b.md", modified: 1_700_000_000)])      // a note saved
        _ = cache.groups(in: changed, place: .folder("A"), state: state)
        #expect(cache.madeCount == 4)
        _ = cache.groups(in: changed, place: .folder("A"), state: state, now: Date().addingTimeInterval(3 * 86_400))      // the next days
        #expect(cache.madeCount == 5)
        cache.reset()
        _ = cache.groups(in: changed, place: .folder("A"), state: state)
        #expect(cache.madeCount == 6)
    }

    @Test func aCachedListIsTheOneThatIsMadeFromScratch() {
        let cache = NoteListCache()
        var state = WorkspaceState()
        state.pins = ["A/c.md"]
        let notes = (0..<30).map { note("A/n\($0).md", modified: 1_800_000_000 - Double($0) * 90_000, title: "Note \(($0 * 7) % 30)") } + [note("A/c.md", modified: 1_700_000_000)]
        let idx = index(notes)
        for sort in [NoteSort.modified, .modifiedAscending, .created, .title, .titleDescending] {
            state.setSort(sort, forFolder: "A")
            #expect(cache.groups(in: idx, place: .folder("A"), state: state) == NoteListing.groups(in: idx, place: .folder("A"), state: state), "\(sort)")
        }
    }
}
