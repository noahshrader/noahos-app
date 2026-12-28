import SwiftUI

/// The top of Home on both platforms: the greeting (`Greeting`) as an H1, and the day under it in the body's size in grey. On the Mac they are at the left, the greeting on a line `lineHeight` tall
/// (the sidebar header's, so the two stand level); on the phone (`isCentered`) they are one centered column. `topInset` and `bottomInset` are the room above it and before the briefing. It follows
/// the clock, so a page left open through noon says "afternoon", and through midnight shows the new day.
struct GreetingBanner: View {
    /// The room above the greeting's line, and the room under the day, before the briefing.
    var topInset: CGFloat = 12
    var bottomInset: CGFloat = 28
    /// The height of the greeting's line, which the greeting is centered in; nil: the line is as tall as the greeting.
    var lineHeight: CGFloat?
    /// The greeting and the day in one centered column, rather than at the left.
    var isCentered = false

    @Environment(\.typography) private var typography

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: isCentered ? .center : .leading, spacing: isCentered ? 6 : 4) {
                title(at: context.date).frame(height: lineHeight)
                day(at: context.date)
            }
            .multilineTextAlignment(isCentered ? .center : .leading)
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
            .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
        }
    }

    private func title(at date: Date) -> some View {
        Text(Greeting.text(at: date))
            .font(typography.font(.heading(1)))
            .accessibilityAddTraits(.isHeader)
    }

    private func day(at date: Date) -> some View {
        Text(Greeting.dateText(at: date)).font(typography.font(.body)).foregroundStyle(.secondary)
    }
}
