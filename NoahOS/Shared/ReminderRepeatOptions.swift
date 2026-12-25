import SwiftUI

/// What a reminder's details form asks once it repeats: how often (every n days, weeks…), on which weekdays, and when it ends. The same
/// rows on the Mac (a popover) and the phone (a sheet); the host sets their size (`controlSize`) and puts them where it wants.
struct ReminderRepeatOptions: View {
    @Binding var form: ReminderForm
    let frequency: RepeatFrequency

    var body: some View {
        Stepper("Every \(form.interval) \(form.interval == 1 ? frequency.unit : frequency.unit + "s")", value: $form.interval, in: 1...99)
        if frequency == .weekly {
            HStack(spacing: 4) {
                ForEach(ReminderForm.orderedWeekdays, id: \.self) { day in
                    Toggle(Calendar.current.veryShortWeekdaySymbols[day - 1], isOn: Binding(
                        get: { form.weekdays.contains(day) },
                        set: { if $0 { form.weekdays.insert(day) } else { form.weekdays.remove(day) } }
                    ))
                    .toggleStyle(.button)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                }
            }
        }
        Picker("End Repeat", selection: $form.ending) {
            Text("Never").tag(ReminderForm.Ending.never)
            Text("After").tag(ReminderForm.Ending.after)
            Text("On Date").tag(ReminderForm.Ending.on)
        }
        if form.ending == .after { Stepper(Plural.count(form.count, "time"), value: $form.count, in: 1...999) }
        if form.ending == .on { DatePicker("End Date", selection: $form.endDate, displayedComponents: .date) }
    }
}

/// The picker of the list a reminder is in, the same on the Mac's popover and the phone's sheet. A list the reminder is in but the model does not offer is still shown, so it is not changed by opening the form.
struct ReminderListPicker: View {
    @Binding var form: ReminderForm
    @Environment(TasksModel.self) private var tasks

    var body: some View {
        Picker("List", selection: $form.listID) {
            if let own = form.reminder.list, !tasks.lists.contains(own) { Text(own.name).tag(own.id) }
            ForEach(tasks.lists) { Text($0.name).tag($0.id) }
        }
    }
}

/// The picker of how often a reminder repeats; its options follow (`ReminderRepeatOptions`). A rule the form cannot say is shown as "Custom", so it is kept as it is.
struct ReminderRepeatPicker: View {
    @Binding var form: ReminderForm

    var body: some View {
        Picker("Repeat", selection: $form.repetition) {
            Text("Never").tag(ReminderForm.Repetition.never)
            ForEach(RepeatFrequency.allCases, id: \.self) { Text($0.adverb).tag(ReminderForm.Repetition.every($0)) }
            if form.reminder.repeatRule?.isCustom == true { Text("Custom").tag(ReminderForm.Repetition.custom) }
        }
    }
}
