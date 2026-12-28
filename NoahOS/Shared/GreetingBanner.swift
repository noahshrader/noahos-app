import SwiftUI

/// The top of Home on both platforms: the greeting (`Greeting`) as an H1, and the day under it in the body's size and the secondary colour, centered in a band of its own, with no title above it. The band is
/// 35% of the height of the scroll view it is in (a `vh` of 35), so it is the same share of the screen on every device and window size. It
/// follows the clock, so a page left open through noon says "afternoon".
struct GreetingBanner: View {
    /// The share of the scroll view's visible height that the band takes.
    static let share: CGFloat = 0.35

    @Environment(\.typography) private var typography

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 6) {
                Text(Greeting.text(at: context.date))
                    .font(typography.font(.heading(1)))
                    .accessibilityAddTraits(.isHeader)
                Text(Greeting.dateText(at: context.date))
                    .font(typography.font(.body))
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical) { height, _ in height * Self.share }
        }
    }
}
