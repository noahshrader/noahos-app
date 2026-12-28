import SwiftUI

/// The planner's days on the Mac (`PlannerDays`), at the top of the list (`NoteListView`): the month where the folder's name starts and Today where the header's last icon ends
/// (`ListHeader`); a day's note opens in the note view with the folder open staying (`inPlace`: not the year's folder it is in), and a day with no note asks whether to make it (`VaultStore.openDailyNote`: from the day template, in the year's folder, made too where it is not there yet).
struct MacPlannerDays: View {
    @Environment(VaultStore.self) private var store
    /// The day without a note that was chosen: the question whether to make it is up.
    @State private var dayToMake: CalendarDay?

    private var planner: String { store.state.goals.plannerFolder }

    var body: some View {
        PlannerDays(index: store.index, planner: planner, openNoteID: store.noteSelection,
                    open: { id in NoteKeyboard.leave(); store.open(noteID: id, inPlace: true) },      // in the note view, the folder open staying
                    chooseMissing: { day in NoteKeyboard.leave(); dayToMake = day },
                    insets: .init(edge: ListHeader.leadingEdgeInset, month: ListHeader.nameLeading - ListHeader.leadingEdgeInset,
                                  today: ListHeader.glyphTrailing - ListHeader.leadingEdgeInset),
                    boxFill: Surface.panel)      // the list's background: the notes scroll under the days, and do not show through a box
            .alert(dayToMake.map { "Create a Note for \(date(of: $0).formatted(.dateTime.weekday(.wide).month(.wide).day().year()))?" } ?? "",
                   isPresented: .isPresent($dayToMake), presenting: dayToMake) { day in
                Button("Create") { store.openDailyNote(on: date(of: day), inPlace: true) }
                Button("Cancel", role: .cancel) {}
            } message: { day in
                Text(store.state.dailyNote.template == nil
                     ? "“\(day.key)” will be made in \(DailyNote.yearFolder(for: day, planner: planner)), empty: no day template is chosen in Settings."
                     : "“\(day.key)” will be made in \(DailyNote.yearFolder(for: day, planner: planner)) from the day template.")
            }
    }

    private func date(of day: CalendarDay) -> Date { day.date(in: DailyNote.calendar()) }
}
