import SwiftUI

/// A row of the first section of the planner folder's list (`PlannerItem`: the day's note, Progress, the development plan): the kind's icon, vertically centred before the
/// row's title ("Daily Note", "2026 Progress", "Development Plan") and, under it, where it has more, what it adds (the day, for the day's note). Otherwise as the list's notes
/// are, which the hosts set it in: a row of the list, the Mac's selecting the note or the view.
struct PlannerItemRow: View {
    let item: PlannerItem
    let titleFont: Font
    let detailFont: Font
    /// How tall the row is: as tall as the list's notes where the host says (the Mac's), else as its text needs.
    var height: CGFloat?
    /// The icon's colour: grey on the Mac, the accent on the phone, as the folders' icons are.
    var iconColor: Color = .secondary

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.symbol).font(.body).foregroundStyle(iconColor).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.kind.title).font(titleFont).lineLimit(1)
                if let detail = item.kind.detail(of: item.note) { Text(detail).font(detailFont).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }
}
