import SwiftUI

/// A count as Apple draws a badge: a circle for a number of one digit, a capsule that widens for more, in the accent colour with white text (the inbox's
/// notes beside its row, the open tasks of the day over the Tasks tab). On the accent's own highlight (a chosen row) the colours swap, so that it stays
/// seen. Nothing for none.
struct CountBadge: View {
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.accentSolid) private var accentSolid
    let count: Int

    /// The circle's side, which is also the capsule's height.
    private static let side: CGFloat = 16

    var body: some View {
        if count > 0 {
            let onHighlight = prominence == .increased
            Text(count, format: .number)
                .themedFont(.caption, weight: .semibold).monospacedDigit()
                .foregroundStyle(onHighlight ? accentSolid : Color.white)
                .padding(.horizontal, 5)
                .frame(minWidth: Self.side, minHeight: Self.side)
                .background(Capsule().fill(onHighlight ? Color.white : accentSolid))
                .accessibilityLabel("\(count)")
        }
    }
}

/// The number at the end of a sidebar row (a folder's notes, a tag's): as the system draws a row's count, in the secondary colour, but in the theme's typeface, which SwiftUI's own `.badge`
/// cannot take (it ignores the font). Rows draw their counts with this, not with `.badge`. Nothing for none.
struct RowCount: View {
    let count: Int

    /// How far the system's own count ends from the row's edge, which the inbox's badge (`CountBadge`) ends at too.
    static let trailingInset: CGFloat = 3.5

    var body: some View {
        if count > 0 {
            Text(count, format: .number)
                .themedFont(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.trailing, Self.trailingInset)
        }
    }
}
