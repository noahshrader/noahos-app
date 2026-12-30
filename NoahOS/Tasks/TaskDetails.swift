import SwiftUI

/// A reminder's details, in a popover from its row: the list, the date and time, how it repeats and its notes. Nothing changes
/// until Save, and only what was changed is sent.
struct TaskDetailsForm: View {
    let reminder: Reminder

    @Environment(TasksModel.self) private var tasks
    @Environment(\.dismiss) private var dismiss

    @State private var form: ReminderForm
    @State private var dateChoice = ReminderDateChoice()

    /// The days and months the date can be chosen from by name: those the Tasks view is made of.
    private var destinations: [ReminderDestination] { ReminderSchedule.destinations(today: tasks.today) }

    init(reminder: Reminder) {
        self.reminder = reminder
        _form = State(initialValue: ReminderForm(reminder: reminder))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(reminder.title).themedFont(.headline).lineLimit(2)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    label("List")
                    ReminderListPicker(form: $form)
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Date")
                    VStack(alignment: .leading, spacing: 6) {
                        ReminderDateMenu(choice: $dateChoice, date: $form.date, destinations: destinations).labelsHidden()
                        if dateChoice.isCustom(form.date, among: destinations) { DatePicker("Date", selection: $form.date, displayedComponents: .date).labelsHidden() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Time")
                    HStack {
                        Toggle("Time", isOn: $form.hasTime).labelsHidden()
                        if form.hasTime { DatePicker("Time", selection: $form.time, displayedComponents: .hourAndMinute).labelsHidden() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Repeat")
                    ReminderRepeatPicker(form: $form)
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let frequency = form.repetition.frequency { ReminderRepeatOptions(form: $form, frequency: frequency).controlSize(.small) }

            TextField("Notes", text: $form.notes, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func label(_ text: String) -> some View { Text(text).foregroundStyle(.secondary) }

    private func save() {
        let change = form.change
        dismiss()
        Task { await tasks.edit(reminder.id, change) }
    }
}
