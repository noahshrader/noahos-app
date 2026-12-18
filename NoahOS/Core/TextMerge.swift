import Foundation

/// A three-way merge of a note's text by lines: what the note was (`base`), what the person has made of it (`mine`) and what it
/// is on disk now (`theirs`). Changes to different lines are both kept; a change made on both sides to the same lines, or
/// anything that cannot be told apart from that, is a `.conflict`, which is for the person to choose between (nothing is ever
/// settled by guessing). Pure: it knows nothing of files, and compares lines as bytes, so the text it hands back is the sides' own.
///
/// What counts as the same place:
/// - Replacing or deleting lines that the other side also replaced or deleted (any line in common) is a conflict, unless both made
///   the very same change, which is then made once.
/// - Lines replaced next to one another (line 3 on one side, line 4 on the other) are different lines and both stand.
/// - Two sides adding lines at the same place conflict unless they added the same lines. Lines added at the edge of a changed
///   range (after a replaced last line, say) go where they were put.
/// - Lines added inside a range the other side replaced or deleted conflict.
///
/// It gives up, as a conflict, on a note one side changed by more than `maxChangedLines` lines: the diff's memory grows with the
/// square of that, and a rewrite that large is for the person to look at.
nonisolated enum TextMerge {
    enum Result: Equatable, Sendable {
        case merged(String)
        case conflict
    }

    static let maxChangedLines = 1000

    /// Whether two texts are the same bytes. Swift's own == calls a composed and a decomposed é the same, and a change of that kind is
    /// still a change.
    static func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    static func merge(base: String, mine: String, theirs: String) -> Result {
        if same(mine, theirs) || same(theirs, base) { return .merged(mine) }
        if same(mine, base) { return .merged(theirs) }
        guard let diff = Diff(base: base, mine: mine, theirs: theirs) else { return .conflict }

        var output: [UInt8] = []
        var position = 0                     // the next line of the base not yet written
        for cluster in diff.clusters {
            for line in diff.base[position..<cluster.base.lowerBound] { output += line }
            switch cluster.kind {
            case .mine, .same: for line in diff.lines(of: cluster, .mine) { output += line }
            case .theirs: for line in diff.lines(of: cluster, .theirs) { output += line }
            case .conflict: return .conflict
            }
            position = cluster.base.upperBound
        }
        for line in diff.base[position...] { output += line }
        return .merged(String(decoding: output, as: UTF8.self))
    }

    /// A place in the note that one side changed, or both: for the person to see what a choice between the versions would do.
    struct Region: Equatable, Sendable, Identifiable {
        enum Kind: Equatable, Sendable {
            case mine            // only the person changed it
            case theirs          // only the file's other writer did
            case same            // both made the very same change
            case conflict        // both changed the same lines, differently
        }
        /// Where it starts (1 is the note's first line, counted in the note as it was) and what its lines were, are, and became.
        let line: Int
        let kind: Kind
        let base: [String]
        let mine: [String]
        let theirs: [String]
        var id: Int { line }
    }

    /// What each side changed, place by place, in the order of the note. The places are the ones `merge` goes by: it is a `.conflict`
    /// exactly when one of these is. Nil when a side changed more than `maxChangedLines` lines.
    static func regions(base: String, mine: String, theirs: String) -> [Region]? {
        guard let diff = Diff(base: base, mine: mine, theirs: theirs) else { return nil }
        func text(_ lines: [ArraySlice<UInt8>]) -> [String] {
            lines.map { line in
                let string = String(decoding: line, as: UTF8.self)
                return string.hasSuffix("\n") ? String(string.dropLast()) : string
            }
        }
        return diff.clusters.map { cluster in
            Region(line: cluster.base.lowerBound + 1, kind: cluster.kind, base: text(Array(diff.base[cluster.base])),
                   mine: text(diff.lines(of: cluster, .mine)), theirs: text(diff.lines(of: cluster, .theirs)))
        }
    }

    // MARK: Places

    private enum Side { case mine, theirs }

    /// The hunks of both sides, grouped into places: hunks that share a line of the base, or are additions at the very same place,
    /// are one place; hunks next to one another are not (line 3 on one side and line 4 on the other are different places, and an
    /// addition at the edge of a changed range goes where it was put).
    private struct Cluster {
        var base: Range<Int>
        var mine: [Hunk] = []
        var theirs: [Hunk] = []
        var isSame = false

        var kind: Region.Kind {
            if theirs.isEmpty { return .mine }
            if mine.isEmpty { return .theirs }
            return isSame ? .same : .conflict
        }
    }

    private struct Diff {
        let base: [ArraySlice<UInt8>]
        let mineLines: [ArraySlice<UInt8>]
        let theirsLines: [ArraySlice<UInt8>]
        let clusters: [Cluster]

        init?(base: String, mine: String, theirs: String) {
            var table = LineTable()
            let b = table.lines(of: base), m = table.lines(of: mine), t = table.lines(of: theirs)
            guard let mineHunks = TextMerge.hunks(from: b.ids, to: m.ids), let theirsHunks = TextMerge.hunks(from: b.ids, to: t.ids) else { return nil }
            self.base = b.slices; mineLines = m.slices; theirsLines = t.slices

            // In the order of the base's lines, an addition before a change that starts at the same line.
            let all = (mineHunks.map { ($0, Side.mine) } + theirsHunks.map { ($0, Side.theirs) })
                .sorted { ($0.0.base.lowerBound, $0.0.base.isEmpty ? 0 : 1) < ($1.0.base.lowerBound, $1.0.base.isEmpty ? 0 : 1) }
            var clusters: [Cluster] = []
            for (hunk, side) in all {
                if let last = clusters.last,
                   hunk.base.lowerBound < last.base.upperBound || (hunk.base.isEmpty && last.base.isEmpty && hunk.base.lowerBound == last.base.lowerBound) {
                    clusters[clusters.count - 1].base = last.base.lowerBound..<max(last.base.upperBound, hunk.base.upperBound)
                    if side == .mine { clusters[clusters.count - 1].mine.append(hunk) } else { clusters[clusters.count - 1].theirs.append(hunk) }
                } else {
                    clusters.append(Cluster(base: hunk.base, mine: side == .mine ? [hunk] : [], theirs: side == .theirs ? [hunk] : []))
                }
            }
            // The same change on both sides is one change, not a conflict.
            self.clusters = clusters.map { cluster in
                var cluster = cluster
                cluster.isSame = !cluster.mine.isEmpty && !cluster.theirs.isEmpty && Self.sameChanges(cluster, m.slices, t.slices)
                return cluster
            }
        }

        private static func sameChanges(_ cluster: Cluster, _ mine: [ArraySlice<UInt8>], _ theirs: [ArraySlice<UInt8>]) -> Bool {
            cluster.mine.count == cluster.theirs.count
                && zip(cluster.mine, cluster.theirs).allSatisfy { $0.base == $1.base && mine[$0.other] == theirs[$1.other] }
        }

        /// The lines of a place as one side has them: its own changes made to the base's lines.
        func lines(of cluster: Cluster, _ side: Side) -> [ArraySlice<UInt8>] {
            let hunks = side == .mine ? cluster.mine : cluster.theirs, source = side == .mine ? mineLines : theirsLines
            var result: [ArraySlice<UInt8>] = []
            var position = cluster.base.lowerBound
            for hunk in hunks {
                result += base[position..<hunk.base.lowerBound]
                result += source[hunk.other]
                position = hunk.base.upperBound
            }
            result += base[position..<cluster.base.upperBound]
            return result
        }
    }

    /// Where an offset (in UTF-16 units, as an `NSRange` has them) of the text `old` is in `new`, which is `old` with lines changed:
    /// the same place in the same line if the line is still there, moved by the lines added or taken away above it, and at the
    /// start of what replaced it if it was changed.
    static func offset(_ offset: Int, from old: String, to new: String) -> Int {
        var table = LineTable()
        let oldLines = table.lines(of: old), newLines = table.lines(of: new)
        func starts(_ lines: [ArraySlice<UInt8>]) -> [Int] {
            var result = [0]
            for line in lines { result.append(result.last! + String(decoding: line, as: UTF8.self).utf16.count) }
            return result
        }
        let oldStarts = starts(oldLines.slices), newStarts = starts(newLines.slices)
        if offset >= oldStarts.last! { return newStarts.last! }
        guard let changes = hunks(from: oldLines.ids, to: newLines.ids) else { return min(offset, newStarts.last!) }
        let line = oldStarts.lastIndex { $0 <= offset }!, column = offset - oldStarts[line]
        var shift = 0
        for hunk in changes {
            if hunk.base.upperBound <= line { shift += hunk.other.count - hunk.base.count; continue }
            if hunk.base.lowerBound > line { break }
            return newStarts[min(hunk.other.lowerBound, newLines.slices.count)]     // the line was replaced: where its replacement starts
        }
        let target = line + shift
        return newStarts[target] + min(column, newStarts[target + 1] - newStarts[target])
    }

    // MARK: Lines

    /// A change to a text: the lines of the first that were replaced (none for an addition) and the lines of the second that took
    /// their place (none for a deletion).
    struct Hunk: Equatable {
        var base: Range<Int>
        var other: Range<Int>
    }

    /// Lines, each with its own line ending, so that joining them gives back the text exactly; a last line with no ending is a
    /// different line from the same words with one. Equal lines share an id.
    private struct LineTable {
        private var ids: [ArraySlice<UInt8>: Int] = [:]

        mutating func lines(of text: String) -> (slices: [ArraySlice<UInt8>], ids: [Int]) {
            let bytes = Array(text.utf8)
            var slices: [ArraySlice<UInt8>] = []
            var start = 0
            for (index, byte) in bytes.enumerated() where byte == 0x0A {
                slices.append(bytes[start...index])
                start = index + 1
            }
            if start < bytes.count { slices.append(bytes[start...]) }
            return (slices, slices.map { line in
                if let id = ids[line] { return id }
                ids[line] = ids.count
                return ids.count - 1
            })
        }
    }

    // MARK: Difference

    /// Myers' difference of two sequences, as the changes that turn `a` into `b`; nil when there are more than `maxChangedLines`
    /// lines added and taken away.
    static func hunks(from a: [Int], to b: [Int]) -> [Hunk]? {
        var head = 0
        while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
        var tailA = a.count, tailB = b.count
        while tailA > head, tailB > head, a[tailA - 1] == b[tailB - 1] { tailA -= 1; tailB -= 1 }
        let n = tailA - head, m = tailB - head
        if n == 0 && m == 0 { return [] }
        if n == 0 || m == 0 { return [Hunk(base: head..<tailA, other: head..<tailB)] }

        let limit = min(n + m, maxChangedLines)
        let offset = limit + 1
        var v = [Int](repeating: 0, count: 2 * limit + 3)
        var trace: [[Int]] = []         // v before each round, from -d through d
        var found: Int?
        search: for d in 0...limit {
            trace.append(Array(v[(offset - d)...(offset + d)]))
            for k in stride(from: -d, through: d, by: 2) {
                var x = (k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1])) ? v[offset + k + 1] : v[offset + k - 1] + 1
                var y = x - k
                while x < n, y < m, a[head + x] == b[head + y] { x += 1; y += 1 }
                v[offset + k] = x
                if x >= n && y >= m { found = d; break search }
            }
        }
        guard let rounds = found else { return nil }

        // Walk back from the end, one added or taken-away line per round; the lines between are the same on both sides.
        var steps: [(from: (x: Int, y: Int), to: (x: Int, y: Int))] = []
        var x = n, y = m
        for d in stride(from: rounds, to: 0, by: -1) {
            let before = trace[d]               // v after round d-1, for k in -d...d (the ends are not read)
            func value(_ k: Int) -> Int { before[k + d] }
            let k = x - y
            let previousK = (k == -d || (k != d && value(k - 1) < value(k + 1))) ? k + 1 : k - 1
            let previousX = value(previousK), previousY = previousX - previousK
            steps.append(previousK == k + 1 ? ((previousX, previousY), (previousX, previousY + 1)) : ((previousX, previousY), (previousX + 1, previousY)))
            x = previousX; y = previousY
        }

        var result: [Hunk] = []
        for step in steps.reversed() {
            if let last = result.last, last.base.upperBound == head + step.from.x, last.other.upperBound == head + step.from.y {
                result[result.count - 1].base = last.base.lowerBound..<(head + step.to.x)
                result[result.count - 1].other = last.other.lowerBound..<(head + step.to.y)
            } else {
                result.append(Hunk(base: (head + step.from.x)..<(head + step.to.x), other: (head + step.from.y)..<(head + step.to.y)))
            }
        }
        return result
    }
}
