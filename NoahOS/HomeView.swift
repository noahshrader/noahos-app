import SwiftUI

/// Home: one page in the place of the note list and the note. It shows the weekly goals check's results (`GoalsPage`) under a greeting, each section a
/// heading that rolls up over a card (`PageSectionStyle.foldingCards`, as on the phone), which the vault remembers (`VaultState.toggleHomeSection`).
struct HomeView: View {
    @Environment(VaultStore.self) private var store
    /// The widest the page is, which it is centered at: about the measure of a comfortable line of text, with the cards and the charts in it.
    private static let maxWidth: CGFloat = 760

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner()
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
                      isFolded: { store.state.foldedHomeSections.contains($0) },
                      toggle: { title in store.updateState { $0.toggleHomeSection(title) } }) { title, accessory, isFolded, toggle in
            HomeSectionHeader(title: title, accessory: accessory, isFolded: isFolded, toggle: toggle)
        }
    }
}

/// A section's heading: its title (what stands beside it on its line), and at the far right a chevron that rolls the section up or opens it. A click on
/// the heading does the same.
private struct HomeSectionHeader: View {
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
