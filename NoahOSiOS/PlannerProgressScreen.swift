import SwiftUI

/// Progress, in two sheets over the planner folder's list (one for each card of `PlannerProgressCards`), each up at three quarters of the screen with its
/// grab handle showing (it goes down with a swipe; the year's also goes up to the full height, `threeQuarterSheet(canGoFull:)`): the weekly goals check's results, read from its note in the vault (the Mac's own `GoalsPage`), in one
/// scroll under the sheet's title (`SheetTitle`, as the reminder's details have), with the bar above it staying and showing the name small once the title
/// has scrolled away (`sheetTitleBar`). Each section is an outlined card with its heading small inside it at the top left and nothing that rolls up
/// (`PageSectionStyle.headedCards`): the focus sheet has the one, with the foci in it and no heading (the sheet's title is its heading); the other, under the year's Progress title, has the rest.
/// Nothing is written.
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
                    .environment(\.pageSectionStyle, .headedCards)
                    .padding(.horizontal, SheetLayout.inset)
            }
            .padding(.bottom, 24)
        }
        .sheetTitleBar(title)
        .sheetCloseButton()
        .refreshable { vault.reload() }
    }
}
