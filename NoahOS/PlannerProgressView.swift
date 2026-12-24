import SwiftUI

/// Progress: the view the planner folder's Progress row shows in the note's place (`VaultStore.showProgress`). It is the weekly goals check's results
/// (`GoalsPage`), each section a heading that rolls up over a card (`PageSectionStyle.foldingCards`; the phone's Progress sheets have no folding, `PageSectionStyle.headedCards`), which the vault remembers
/// (`VaultState.toggleProgressSection`).
struct PlannerProgressView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    /// The widest the page is, which it is centered at: about the measure of a comfortable line of text, with the cards and the charts in it.
    private static let maxWidth: CGFloat = 760

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Planner.progressTitle()).font(typography.font(.noteTitle)).padding(.top, 8)      // the title, as a note has its own
                GoalsPage(content: store.goalsContent, progressNote: store.state.goals.progressNote)
                    .environment(\.pageSectionStyle, style)
            }
            .frame(maxWidth: Self.maxWidth)
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, 24)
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
    @Environment(\.typography) private var typography

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(typography.font(.heading(FeedMarkdown.sectionLevel))).fixedSize(horizontal: false, vertical: true)
                accessory
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isFolded ? -90 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(isFolded ? "Show" : "Hide")
        .accessibilityAddTraits(.isHeader)
    }
}
