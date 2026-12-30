import SwiftUI

/// What the phone's sheets share, so that one number changes them all: a sheet with a title (a reminder's details) is laid out from these and `SheetTitle`, and
/// `threeQuarterSheet` and `sheetTitleBar` are the rest of how a sheet is made.
enum SheetLayout {
    /// The room between a title and the first group of rows under it.
    static let titleGap: CGFloat = 16
    /// What a form puts round its section headings itself, which the title takes off so that it sits in line with the rows, at the top (measured with `-devDetails`,
    /// with the form as `sheetForm` makes it): in from its group's edge, down from the top, and the room it leaves under.
    static let formHeaderInset: CGFloat = 20
    static let formHeaderTop: CGFloat = 9
    static let formHeaderBottom: CGFloat = 10
}

/// The name a sheet is about, at the top of its form, in the size of a note's title (`Typography.Role.noteTitle`): the heading of the form's first section, so it goes up
/// with the content, and the bar above it, which stays, then shows the name small (`sheetTitleBar`).
struct SheetTitle: View {
    let text: String
    @Environment(\.typography) private var typography

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(typography.font(.noteTitle))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)      // a long name takes the lines it needs, and is never cut off
            .accessibilityAddTraits(.isHeader)
            .textCase(nil).foregroundStyle(.primary)
            .padding(.horizontal, -SheetLayout.formHeaderInset)
            .padding(.top, -SheetLayout.formHeaderTop)
            .padding(.bottom, SheetLayout.titleGap - SheetLayout.formHeaderBottom)
    }
}

#if os(iOS)
extension View {
    /// A form that has a `SheetTitle` for the heading of its first section: nothing above it and no least height for a heading, which are what
    /// `SheetLayout`'s form numbers are measured with.
    func sheetForm() -> some View {
        contentMargins(.top, 0, for: .scrollContent).environment(\.defaultMinListHeaderHeight, 0)
    }

    /// The system's close button, the glass X, at the top right of a phone sheet's bar: it closes the sheet, as a swipe down does. Every sheet has one,
    /// in its navigation stack's content (the Mac's sheets have buttons of their own).
    func sheetCloseButton() -> some View { modifier(SheetCloseButton()) }

    /// The small title in the bar of a sheet whose `SheetTitle` is the first thing in what this scrolls: the bar is always there, as it
    /// is on a sheet with a plain title, and is empty until the title in the content has gone up under it, when the name comes up in it.
    func sheetTitleBar(_ title: String) -> some View {
        modifier(SheetTitleBar(title: title))
    }
}

private struct SheetCloseButton: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        #else
        content
        #endif
    }
}

private struct SheetTitleBar: ViewModifier {
    let title: String
    /// How far the content is scrolled before its own title is under the bar.
    private static let reveal: CGFloat = 32
    @State private var titleScrolledAway = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Self.reveal } action: { _, away in
                titleScrolledAway = away
            }
            .navigationTitle(title)      // what is read out and what a back button would say
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).themedFont(.headline, voice: .heading).lineLimit(1).opacity(titleScrolledAway ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: titleScrolledAway)
                        .accessibilityHidden(true)
                }
            }
    }
}
#endif

extension View {
    /// How every sheet on the phone comes up: at three quarters of the screen, its one height, so it never goes up to full height (what does not fit scrolls and never
    /// lifts it), with no grab handle, on the system's own background (the glass). A pull down on its content, once that is at its top, takes the sheet with it
    /// (`.resizes`), so a sheet is swiped down from anywhere on it, and nothing on it reloads when pulled: a sheet only shows what is already there. It is closed with
    /// its close button too (`sheetCloseButton`). The Mac's sheets have a size of their own.
    @ViewBuilder func threeQuarterSheet() -> some View {
        #if os(iOS)
        presentationDetents([.fraction(0.75)])
            .presentationDragIndicator(.hidden)
            .presentationContentInteraction(.resizes)
        #else
        self
        #endif
    }
}
