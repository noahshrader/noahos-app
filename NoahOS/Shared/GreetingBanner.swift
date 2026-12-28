import SwiftUI

/// The top of Home on both platforms: the greeting (`Greeting`) in the page title's size (`Typography.Role.pageTitle`, one up from an H1), the day under it in the body's size in grey, and, where
/// there is one to open, a pill button for today's note (`openTodaysNote`): its calendar page shows the day of the month, and a grey chevron ends it. On the Mac the greeting is at the left and the button
/// at the far right, on a line `lineHeight` tall (the sidebar header's, so the two stand level), and a window too narrow for both puts the button under the day; on the phone (`isCentered`) all three are one
/// centered column. `topInset` and `bottomInset` are the room above it and before the briefing. It follows the clock, so a page left open through noon says "afternoon", and through midnight shows the new day.
struct GreetingBanner: View {
    /// Opens today's note; nil where there is none to open (the phone, before the Mac has made it).
    var openTodaysNote: (() -> Void)?
    /// The room above the greeting's line, and the room under the day (or the button), before the briefing.
    var topInset: CGFloat = 12
    var bottomInset: CGFloat = 28
    /// The height of the greeting's line, which the greeting and the button are centered in; nil: the line is as tall as they are.
    var lineHeight: CGFloat?
    /// The greeting, the day and the button in one centered column, rather than at the left and the far right.
    var isCentered = false

    @Environment(\.typography) private var typography

    var body: some View {
        TimelineView(.everyMinute) { context in
            if isCentered {
                VStack(spacing: 14) {
                    VStack(spacing: 6) { title(at: context.date); day(at: context.date) }
                    button(at: context.date)
                }
                .multilineTextAlignment(.center)
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
                .frame(maxWidth: .infinity)
            } else {
                leftAligned(at: context.date)
            }
        }
    }

    private func leftAligned(at date: Date) -> some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 16) {
                    title(at: date)
                    Spacer(minLength: 0)
                    button(at: date)
                }
                .frame(height: lineHeight)
                day(at: date)
            }
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) { title(at: date); day(at: date) }
                button(at: date)
            }
        }
        .padding(.top, topInset)
        .padding(.bottom, bottomInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(at date: Date) -> some View {
        Text(Greeting.text(at: date))
            .font(typography.font(.pageTitle))
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityAddTraits(.isHeader)
    }

    private func day(at date: Date) -> some View {
        Text(Greeting.dateText(at: date)).font(typography.font(.body)).foregroundStyle(.secondary)
    }

    /// The button's icon is the calendar page of the day it is.
    @ViewBuilder private func button(at date: Date) -> some View {
        if let openTodaysNote {
            Button(action: openTodaysNote) {
                HStack(spacing: 8) {
                    Label("Today’s note", systemImage: Greeting.calendarSymbol(at: date))
                    FoldChevron(isFolded: true).foregroundStyle(.secondary)      // a right chevron, as an accordion's rolled-up heading has, in the next shade down from the text
                }
            }
            .buttonStyle(PillButtonStyle())
        }
    }
}
