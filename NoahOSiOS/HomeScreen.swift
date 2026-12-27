import SwiftUI

/// Home: a greeting, under it the planner's cards (`PlannerProgressCards`: the day's note, This Week and Progress, the last two opening in a sheet), and under them the weekly goals
/// check's results (the Mac's own `GoalsPage`), each section a heading that rolls up over a card (`PageSectionStyle.foldableCards`, which the vault remembers, as Progress's sheets
/// have it: `VaultState.toggleProgressSection`). The Mac's Home is the same page. Nothing is written.
struct HomeScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    /// The part of Progress shown in a sheet (`PlannerProgressCards`).
    @State private var progressPart: GoalsPage.Part?

    var body: some View {
        NavigationStack {
            if vault.vaultURL == nil { NeedsVault() } else { page }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 0) {
                GreetingBanner()
                if vault.state.plannerFolder != nil {
                    PlannerProgressCards(day: vault.plannerCardsDay, content: vault.goalsContent, openNote: openNote, open: { progressPart = $0 })
                        .padding(.horizontal, SectionCard.inset).padding(.bottom, SectionCard.gap)      // the margins the Notes list gives them
                }
                GoalsPage(content: vault.goalsContent, progressNote: vault.state.goals.progressNote)
                    .environment(\.pageSectionStyle, .foldableCards(isFolded: { vault.state.foldedProgressSections.contains($0) }, toggle: { vault.toggleProgressSection($0) }))
                    .padding(.horizontal)
            }
            .padding(.bottom, SectionCard.gap)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SearchToolbarItem() }
        .sheet(item: $progressPart) { PlannerProgressScreen(part: $0) }
        #if DEBUG
        .opensDebugCards(progress: $progressPart) {
            for _ in 0..<50 where vault.plannerCardsDay == nil { try? await Task.sleep(for: .milliseconds(100)) }      // the vault is read first
            if let day = vault.plannerCardsDay { openNote(day.id) }
        }
        #endif
    }

    /// The day's note is read in Notes, in the folder it is kept in, as a note opened from a search is.
    private func openNote(_ id: String) {
        vault.open(noteID: id)
        navigation.show(id, in: vault)
    }
}
