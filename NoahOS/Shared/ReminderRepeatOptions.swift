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
        if form.ending == .after { Stepper("\(form.count) time\(form.count == 1 ? "" : "s")", value: $form.count, in: 1...999) }
        if form.ending == .on { DatePicker("End Date", selection: $form.endDate, displayedComponents: .date) }
    }
}
