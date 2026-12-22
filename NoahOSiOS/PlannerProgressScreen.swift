import SwiftUI

/// Progress, pushed from the planner folder's list: the weekly goals check's results, read from its note in the vault (the Mac's own `GoalsPage`), all of it in one
/// scroll under its title, which sits at the top of the page as a note's does and scrolls with it, each section a heading that rolls up over a card (`PageSectionStyle.foldableCards`, as on the Mac), which the vault remembers
/// (`VaultState.toggleProgressSection`). Nothing is written.
struct PlannerProgressScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.typography) private var typography

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Planner.progressTitle())
                    .font(typography.font(.noteTitle))
                    .padding(.horizontal, PreviewFragment.gutter + NSTextContainer().lineFragmentPadding)      // where a note's title starts: the text view's inset and its container's padding
                    .padding(.top, NoteTitleSpacing.top).padding(.bottom, NoteTitleSpacing.bottom)
                    .accessibilityAddTraits(.isHeader)
                GoalsPage(content: vault.goalsContent, progressNote: vault.state.goals.progressNote)
                    .environment(\.pageSectionStyle, .foldableCards(isFolded: { vault.state.foldedProgressSections.contains($0) }, toggle: vault.toggleProgressSection))
                    .padding(.horizontal)
            }
            .padding(.bottom, 24)
        }
        .refreshable { vault.reload() }
        .navigationBarTitleDisplayMode(.inline)
    }
}
