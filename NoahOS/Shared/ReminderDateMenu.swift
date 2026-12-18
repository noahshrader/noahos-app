import SwiftUI

/// The Date menu of a reminder's details, on the Mac and the phone alike: Today, Tomorrow, the days of the week, the months ahead (as
/// the Tasks view lists them, without their dates) and Custom. `onCustom` is called when Custom is chosen, for the one that asks for the
/// date at once.
struct ReminderDateMenu: View {
    @Binding var choice: ReminderDateChoice
    @Binding var date: Date
    let destinations: [ReminderDestination]
    var onCustom: () -> Void = {}

    var body: some View {
        Picker("Date", selection: selection) {
            ForEach(destinations.filter { $0.kind != .month }) { Text($0.title).tag($0.id) }
            Divider()
            ForEach(destinations.filter { $0.kind == .month }) { Text($0.title).tag($0.id) }
            Divider()
            Text("Custom").tag(ReminderDateChoice.customID)
        }
    }

    private var selection: Binding<String> {
        Binding { choice.selection(for: date, among: destinations) } set: { id in
            var picked = date
            choice.select(id, date: &picked, among: destinations)
            date = picked
            if id == ReminderDateChoice.customID { onCustom() }
        }
    }
}
