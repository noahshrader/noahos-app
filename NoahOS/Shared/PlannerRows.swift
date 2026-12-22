import SwiftUI

/// The icon before a planner row's text, vertically centred in a column of its own: the Progress row's, and the day's note's and the development plan's
/// in the planner's section (`NoteGroup.symbols`). Grey on the Mac, the accent on the phone, as the folders' icons are.
struct PlannerIcon: View {
    let symbol: String
    let color: Color

    /// The column it is centred in, and the room between it and the text.
    static let width: CGFloat = 28, spacing: CGFloat = 12

    var body: some View {
        Image(systemName: symbol).font(.body).foregroundStyle(color).frame(width: Self.width)
    }
}

/// The Progress row in the planner folder's first section: a view, not a note, so it is not a `NoteRow`: its icon, its title (`2026 Progress`) and under it when
/// the goals check last wrote its results (`GoalsContent.updated`), as the list's notes are set, which the hosts set it in.
struct PlannerProgressRow: View {
    /// What it says under its title: the date, as the host's notes show theirs; none before the check has run.
    let detail: String
    let titleFont: Font
    let detailFont: Font
    /// How tall the row is: as tall as the list's notes where the host says (the Mac's), else as its text needs.
    var height: CGFloat?
    var iconColor: Color = .secondary
    /// The colours of its text, which the host changes where the row is selected in the accent.
    var titleColor: Color = .primary
    var detailColor: Color = .secondary

    var body: some View {
        HStack(spacing: PlannerIcon.spacing) {
            PlannerIcon(symbol: Planner.progressSymbol, color: iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(Planner.progressTitle()).font(titleFont).foregroundStyle(titleColor).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(detailFont).foregroundStyle(detailColor).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }
}
