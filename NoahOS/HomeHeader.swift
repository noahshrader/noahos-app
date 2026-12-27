import SwiftUI

/// The top of Home: the greeting, and under it the planner's cards (the day's note, This Week and Progress, `PlannerProgressCards`) in a row to swipe through. The day's note opens
/// where it is kept; This Week and Progress open Progress in the planner.
struct HomeHeader: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            GreetingBanner()
            PlannerProgressCards(day: store.plannerCardsDay, content: store.goalsContent,
                                 openNote: { NoteKeyboard.leave(); store.open(noteID: $0) }, open: { _ in NoteKeyboard.leave(); store.showPlannerProgress() })
        }
    }
}
