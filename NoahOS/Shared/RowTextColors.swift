import SwiftUI

/// The colours of a list row's text, as the list sets them, or white where the row is selected in the accent (the Mac's note list). The notes' rows take them from here.
struct RowTextColors {
    let title: Color
    let detail: Color

    init(onAccent: Bool = false) {
        title = onAccent ? .white : .primary
        detail = onAccent ? .white.opacity(0.75) : .secondary
    }
}

extension View {
    /// The second line of a note's row, the date (and folder) under its title, and what is set as it is, the month over the planner's days (`PlannerDays`): the font and the colour in one
    /// place. The Mac's rows are in the type scale's list detail (`typography`, which a row takes from its model, so that it does not read the environment); the phone's are in the system's
    /// own subheadline, as its titles are in the headline, and ignore it (it is taken there so that every use reads the same). The colour is the row's detail colour (grey, or white on the accent).
    func rowDetailStyle(_ typography: Typography, colors: RowTextColors = RowTextColors()) -> some View {
        #if os(iOS)
        font(.subheadline).foregroundStyle(colors.detail)
        #else
        font(typography.font(.listDetail)).foregroundStyle(colors.detail)
        #endif
    }
}
