import SwiftUI

/// The top of Home on both platforms: the greeting (`Greeting`) as an H1, and the day under it in the body's size in grey, and under that, where `timeline` is given, the Timeline's dots (`TimelineDots`). On the Mac they are at the left, the greeting on a line `lineHeight` tall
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
    /// What the Timeline's dots are made of; nil: there are none under the day.
    var timeline: TimelineSettings?

    @Environment(\.typography) private var typography

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: isCentered ? .center : .leading, spacing: stackSpacing) {
                title(at: context.date).frame(height: lineHeight)
                day(at: context.date)
                dots(at: context.date)
            }
            .multilineTextAlignment(isCentered ? .center : .leading)
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
            .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
        }
    }

    /// The room between the greeting, the day and the dots, which the dots have more of above them (`dotsGap`).
    private var stackSpacing: CGFloat { isCentered ? 6 : 4 }
    /// The room from the day to the dots, in all: twice what it was (16 points centered, 12 at the left).
    private var dotsGap: CGFloat { isCentered ? 32 : 24 }

    private func title(at date: Date) -> some View {
        Text(Greeting.text(at: date))
            .font(typography.font(.heading(1)))
            .accessibilityAddTraits(.isHeader)
    }

    private func day(at date: Date) -> some View {
        Text(Greeting.dateText(at: date)).font(typography.font(.body)).foregroundStyle(.secondary)
    }

    /// The Timeline's dots, with the room above them only where there are any (none until a birthday is set).
    @ViewBuilder private func dots(at date: Date) -> some View {
        let markers = timeline?.markers(on: CalendarDay(date)) ?? []
        if !markers.isEmpty { TimelineDots(markers: markers).padding(.top, dotsGap - stackSpacing) }
    }
}
