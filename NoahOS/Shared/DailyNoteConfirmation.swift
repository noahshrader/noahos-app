import SwiftUI

extension View {
    /// Asks whether to make the note of the day in `day` (a day of the planner's with none), and makes and opens it if so (`VaultCore.openDailyNote`), the folder open staying.
    func confirmingDailyNote(for day: Binding<CalendarDay?>, in vault: VaultCore) -> some View {
        let planner = vault.state.goals.plannerFolder
        func date(of day: CalendarDay) -> Date { day.date(in: DailyNote.calendar()) }
        return alert(day.wrappedValue.map { "Create a Note for \(date(of: $0).formatted(.dateTime.weekday(.wide).month(.wide).day().year()))?" } ?? "",
                     isPresented: .isPresent(day), presenting: day.wrappedValue) { day in
            Button("Create") { vault.openDailyNote(on: date(of: day), inPlace: true) }
            Button("Cancel", role: .cancel) {}
        } message: { day in
            Text(vault.state.dailyNote.template == nil
                 ? "“\(day.key)” will be made in \(DailyNote.yearFolder(for: day, planner: planner)), empty: no day template is chosen in Settings."
                 : "“\(day.key)” will be made in \(DailyNote.yearFolder(for: day, planner: planner)) from the day template.")
        }
    }
}
