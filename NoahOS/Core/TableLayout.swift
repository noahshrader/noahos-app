import CoreGraphics

/// How a table's columns share the width of the text.
nonisolated enum TableLayout {
    /// The widths of columns that want `natural` points each, made to fill `total` exactly. If they all fit, the room that is left is
    /// shared out by what they want. If not, the narrow ones keep what they want and the wide ones share what is left equally. A
    /// column is never narrower than `minimum`, unless the text is too narrow for that, when they share it equally.
    static func columnWidths(wanting natural: [CGFloat], minimum: CGFloat, in total: CGFloat) -> [CGFloat] {
        let n = natural.count
        guard n > 0, total > 0 else { return natural }
        let wanted = natural.map { max($0, minimum) }
        let sum = wanted.reduce(0, +)
        var widths: [CGFloat]
        if sum <= total {
            widths = wanted.map { ($0 * total / sum).rounded(.down) }
        } else {
            widths = wanted
            var fixed = Set<Int>(), room = total
            while fixed.count < n {
                let share = room / CGFloat(n - fixed.count)
                let narrow = (0..<n).filter { !fixed.contains($0) && wanted[$0] <= share }
                if narrow.isEmpty { break }
                for i in narrow { fixed.insert(i); room -= wanted[i] }
            }
            let share = max((room / CGFloat(max(n - fixed.count, 1))).rounded(.down), min(minimum, total / CGFloat(n)))
            for i in 0..<n where !fixed.contains(i) { widths[i] = share }
        }
        let leftover = total - widths.reduce(0, +)
        if leftover > 0 { widths[n - 1] += leftover }   // the points lost to rounding go to the last column, so the table is as wide as the text
        return widths
    }
}
