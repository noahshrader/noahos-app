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
