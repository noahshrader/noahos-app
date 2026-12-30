import SwiftUI

/// The planner's days on the Mac (`PlannerDays`), at the top of the list (`NoteListView`): the month where the folder's name starts and Today where the header's last icon ends
/// (`ListHeader`); a day's note opens in the note view with the folder open staying (`inPlace`: not the year's folder it is in), and a day with no note asks whether to make it (`confirmingDailyNote`, `WorkspaceCore.openDailyNote`: from the day template, in the year's folder, made too where it is not there yet).
struct MacPlannerDays: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    /// The day without a note that was chosen: the question whether to make it is up.
    @State private var dayToMake: CalendarDay?
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    private var planner: String { store.state.goals.plannerFolder }

    var body: some View {
        PlannerDays(index: store.index, planner: planner, openNoteID: store.noteSelection,
                    open: { id in NoteKeyboard.leave(); store.open(noteID: id, inPlace: true) },      // in the note view, the folder open staying
                    chooseMissing: { day in NoteKeyboard.leave(); dayToMake = day },
                    openInWindow: { store.openWindow(for: $0, using: openWindow) },      // as a double click on a note in the list does
                    insets: .init(edge: ListHeader.leadingEdgeInset, month: ListHeader.nameLeading - ListHeader.leadingEdgeInset,
                                  today: ListHeader.glyphTrailing - ListHeader.leadingEdgeInset),
                    boxFill: Surface.panelColor(paper: typography.showsPaper(in: colorScheme)))      // the list's background: the notes scroll under the days, and do not show through a box
            .confirmingDailyNote(for: $dayToMake, in: store)
    }
}
