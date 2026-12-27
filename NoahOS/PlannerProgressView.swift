import SwiftUI

/// The widest the page is, which it is centered at: about the measure of a comfortable line of text, with the cards and the charts in it.
private let pageWidth: CGFloat = 760

/// The weekly goals check's results (`GoalsPage`) under a `header`, each section a heading that rolls up over a card (`PageSectionStyle.foldingCards`, as the phone's Progress sheets
/// have it), which the vault remembers (`VaultState.toggleProgressSection`). It is Progress, which the planner's This Week and Progress cards open in the note's place
/// (`VaultStore.showProgress`, under its title), and Home, which the sidebar's first row opens in the place of the list and the note too (`VaultStore.showHome`, under a greeting).
struct PlannerProgressView<Header: View>: View {
    @Environment(VaultStore.self) private var store
    @ViewBuilder let header: Header

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                GoalsPage(content: store.goalsContent, progressNote: store.state.goals.progressNote)
                    .environment(\.pageSectionStyle, style)
            }
            .frame(maxWidth: pageWidth)
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, SectionCard.gap)
            .frame(maxWidth: .infinity)      // centered, in the room the column has
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)      // what scrolls starts below the window's top strip
    }

    private var style: PageSectionStyle {
        .foldingCards(insets: EdgeInsets(top: SectionCard.gap, leading: 0, bottom: 8, trailing: 0),
                      isFolded: { store.state.foldedProgressSections.contains($0) },
                      toggle: { title in store.toggleProgressSection(title) }) { title, accessory, isFolded, toggle in
            ProgressSectionHeader(title: title, accessory: accessory, isFolded: isFolded, toggle: toggle)
        }
    }
}

/// A section's heading: its title (what stands beside it on its line), and at the far right a chevron that rolls the section up or opens it. A click on
/// the heading does the same.
private struct ProgressSectionHeader: View {
    let title: String
    let accessory: AnyView
    let isFolded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).noteText(.heading(FeedMarkdown.sectionLevel))
                accessory
                Spacer(minLength: 8)
                FoldChevron(isFolded: isFolded).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(isFolded ? "Show" : "Hide")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Progress's title, as a note has its own, at the top of its page.
struct ProgressTitle: View {
    @Environment(\.typography) private var typography

    var body: some View {
        Text(Planner.progressTitle()).font(typography.font(.noteTitle)).padding(.top, 8)
    }
}
