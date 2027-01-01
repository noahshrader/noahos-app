import SwiftUI

// Career Discovery in the Mac's Feed: a row in a section of its own above the topics (only while the feature is switched on in Settings, with a badge of what is new), and, where a topic's summary
// would be, its page (`CareerPage`, which the phone's Feed shows too). The data is the feed's (`CareerFeed`, read from the cloud); nothing here is a note.

/// The Career section's row: its name, when discovery last ran, and a badge of what is new. The same height and selection as a topic's row.
struct CareerFeedRow: View {
    @Environment(CareerModel.self) private var career
    @Environment(\.typography) private var typography
    @Environment(\.accentSolid) private var accentSolid
    let onAccent: Bool
    let isSelected: Bool

    var body: some View {
        let colors = RowTextColors(onAccent: onAccent)
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Feed.careerTitle).lineLimit(1).font(typography.font(.listTitle)).foregroundStyle(colors.title)
                Text(CareerSummary.lastRan(career.feed.status)).lineLimit(1).rowDetailStyle(typography, colors: colors)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CountBadge(count: career.feed.newCount)
                .environment(\.backgroundProminence, onAccent ? .increased : .standard)      // the row draws its own selection, so the badge is told it is on one
        }
        .frame(height: NoteThumbnail.side)
        .background { if isSelected { NoteRow.selection(onAccent: onAccent, accent: accentSolid) } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Feed.careerTitle), \(career.feed.newCount) new")
    }
}
