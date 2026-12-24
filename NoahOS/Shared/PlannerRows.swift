import SwiftUI

/// The icon before a planner row's text, vertically centred in a column of its own: the Progress row's, and the day's note's and the development plan's
/// in the planner's section (`NoteGroup.symbols`). The accent, on the Mac and the phone, as the folders' icons are.
struct PlannerIcon: View {
    let symbol: String
    let color: Color

    /// The column it is centred in, and the room between it and the text.
    static let width: CGFloat = 28, spacing: CGFloat = 12

    var body: some View {
        Image(systemName: symbol).font(.body).foregroundStyle(color).frame(width: Self.width)
    }
}

/// The colours of a list row's text: as the list sets text, or white where the row is selected in the accent (the Mac's note list). The notes' rows and the Progress row take them from here.
struct RowTextColors {
    let title: Color
    let detail: Color
    /// A planner row's icon (`PlannerIcon`): the accent, or white on the row selected in it.
    let icon: Color

    init(onAccent: Bool = false) {
        icon = onAccent ? .white : .accentColor
        title = onAccent ? .white : .primary
        detail = onAccent ? .white.opacity(0.75) : .secondary
    }
}

/// The Progress row in the planner folder's first section: a view, not a note, so it is not a `NoteRow`: its icon, its title (`2026 Progress`) and under it when
/// the goals check last wrote its results (`GoalsContent.updated`), as the list's notes are set, which the hosts set it in.
struct PlannerProgressRow: View {
    /// When the goals check last wrote its results (`GoalsContent.updated`), shown under its title as the notes' rows show their day; none before it has run.
    let updated: Date?
    let titleFont: Font
    let detailFont: Font
    /// How tall the row is: as tall as the list's notes where the host says (the Mac's), else as its text needs.
    var height: CGFloat?
    var iconColor: Color = .accentColor
    var textColors = RowTextColors()

    var body: some View {
        HStack(spacing: PlannerIcon.spacing) {
            PlannerIcon(symbol: Planner.progressSymbol, color: iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(Planner.progressTitle()).font(titleFont).foregroundStyle(textColors.title).lineLimit(1)
                if let updated { Text(updated, format: Date.FormatStyle.noteDay).font(detailFont).foregroundStyle(textColors.detail).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }
}
