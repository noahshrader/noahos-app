import SwiftUI

/// Progress, in two sheets over the planner folder's list (one for each card of `PlannerProgressCards`), each up at three quarters of the screen
/// (it goes down with a swipe; the year's also goes up to the full height, `threeQuarterSheet(canGoFull:)`): the weekly goals check's results, read from its note in the vault
/// (the Mac's own `GoalsPage`), in one
/// scroll under the sheet's title (`SheetTitle`, as the reminder's details have), with the bar above it staying and showing the name small once the title
/// has scrolled away (`sheetTitleBar`). Each section is a heading, as the lists' are, over an outlined card, with a chevron at the far right that rolls it up (`PageSectionStyle.foldableCards`;
/// what is rolled up is the vault's, as the Mac's Progress has it: `VaultState.toggleProgressSection`): the focus sheet has the one, Focus, with the foci in it; the other, under the year's
/// Progress title, has the rest. Nothing of the check is written.
struct PlannerProgressScreen: View {
    @Environment(PhoneVault.self) private var vault
    /// What of the page the sheet shows (`.focus` or `.rest`).
    let part: GoalsPage.Part

    var body: some View {
        NavigationStack { page }.threeQuarterSheet(canGoFull: part == .rest)
    }

    private var title: String { part == .focus ? GoalsPage.focusTitle : Planner.progressTitle() }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetTitle(title)
                GoalsPage(content: vault.goalsContent, progressNote: vault.state.goals.progressNote, part: part)
                    .environment(\.pageSectionStyle, .foldableCards(isFolded: { vault.state.foldedProgressSections.contains($0) }, toggle: { vault.toggleProgressSection($0) }))
                    .padding(.horizontal, SheetLayout.inset)
            }
            .padding(.bottom, SectionCard.gap)
        }
        .sheetTitleBar(title)
        .sheetCloseButton()
    }
}
