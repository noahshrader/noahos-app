import SwiftUI

/// What is being changed in a reminder's details: the form, and what its Date menu has chosen.
private struct ReminderDetailsEdit {
    var form: ReminderForm
    var dateChoice = ReminderDateChoice()

    init(_ reminder: Reminder) { form = ReminderForm(reminder: reminder) }
}

extension View {
    /// A reminder's details in a sheet, and, for a date of its own, a calendar in its place: the details roll down, the calendar comes up,
    /// and when it is cancelled or done it rolls down and the details come back up, with the date it was given if it was done.
    func reminderSheets(editing reminder: Binding<Reminder?>) -> some View {
        modifier(ReminderSheets(reminder: reminder))
    }
}

private struct ReminderSheets: ViewModifier {
    enum Step: Identifiable { case details, calendar; var id: Self { self } }

    @Binding var reminder: Reminder?
    /// What is being changed. Set when the details come up and left as it is when they go down, never cleared: a sheet's content stays on
    /// screen while it rolls down and keeps reading the binding made from this (`Binding($edit)` unwraps it each time), so a nil here
    /// would be read by a view that is still there and stop the app.
    @State private var edit: ReminderDetailsEdit?
    /// The sheet that is up. Changing it takes the one that is up down and brings the other up as soon as it is down.
    @State private var shown: Step?

    func body(content: Content) -> some View {
        content
            .onChange(of: reminder?.id) { _, id in
                guard let reminder, id != nil, shown == nil else { return }       // not while a sheet is up
                edit = ReminderDetailsEdit(reminder)
                shown = .details
            }
            .sheet(item: sheet, onDismiss: dismissed) { step in
                if let current = Binding($edit) {
                    switch step {
                    case .details:
                        ReminderSheet(edit: current, pickDate: { shown = .calendar })
                    case .calendar:
                        ReminderDateCalendar(date: current.wrappedValue.form.date,
                                             done: { date in edit?.form.date = date; shown = .details })
                    }
                }
            }
    }

    /// `shown`, for the sheet. A calendar that is swiped down is a cancelled one.
    private var sheet: Binding<Step?> {
        Binding { shown } set: { step in
            if step == nil, shown == .calendar { cancelDate() } else { shown = step }
        }
    }

    private func cancelDate() {
        edit?.dateChoice.revertCustom()
        shown = .details
    }

    /// Once the details have gone down for good, no reminder is chosen: the next tap, even on the same one, opens them again.
    private func dismissed() {
        guard shown == nil else { return }
        reminder = nil
    }
}

/// A reminder's details: its list, date and time, how it repeats and its notes (the title is written in the list). They are saved as they are edited (a moment after
/// the last change, and as the sheet goes down, whichever way), and only what was changed is sent (`ReminderForm`, the Mac's own): there
/// is nothing to save or cancel, and the sheet is closed by swiping it down.
private struct ReminderSheet: View {
    @Binding var edit: ReminderDetailsEdit
    /// Brings up the calendar for a date of its own.
    let pickDate: () -> Void
    @Environment(TasksModel.self) private var tasks
    /// How long the form is left alone before it is saved, so that notes being typed are not sent a letter at a time.
    private static let settle = Duration.milliseconds(600)
    /// The days and months the date can be chosen from by name: those the Tasks view is made of.
    private var destinations: [ReminderDestination] { ReminderSchedule.destinations(today: tasks.today) }

    var body: some View {
        let reminder = edit.form.reminder
        NavigationStack {
            Form {
                Section {
                    ReminderListPicker(form: $edit.form)
                    ReminderDateMenu(choice: $edit.dateChoice, date: $edit.form.date, destinations: destinations, onCustom: pickDate)
                    if edit.dateChoice.isCustom(edit.form.date, among: destinations) {
                        Button {
                            edit.dateChoice.chooseCustom()
                            pickDate()
                        } label: {
                            LabeledContent("Custom date", value: edit.form.date.formatted(date: .abbreviated, time: .omitted))
                        }
                        .tint(.primary)
                    }
                    Toggle("Time", isOn: $edit.form.hasTime)
                    if edit.form.hasTime { DatePicker("Time", selection: $edit.form.time, displayedComponents: .hourAndMinute) }
                } header: {
                    // The reminder's name, in the size of a note's title (the form never edits it): the first section's heading, so it is not a row
                    // with a shape of its own to cut a long name off, and it scrolls away with the rest. `SheetTitle` puts it where the Progress sheets' is.
                    SheetTitle(reminder.title, inForm: true)
                }
                Section {
                    ReminderRepeatPicker(form: $edit.form)
                    if let frequency = edit.form.repetition.frequency { ReminderRepeatOptions(form: $edit.form, frequency: frequency) }
                }
                Section("Notes") { TextField("Notes", text: $edit.form.notes, axis: .vertical).lineLimit(3...8) }
            }
            .sheetForm()
            .sheetTitleBar(reminder.title)      // the title is the form's first heading, which scrolls; the bar shows the name small once it has
            .sheetCloseButton()
            .task(id: edit.form) {
                try? await Task.sleep(for: Self.settle)
                if !Task.isCancelled { save() }
            }
        }
        .threeQuarterSheet()
        .onDisappear(perform: save)   // down, or away for the calendar: what was changed in the last moment is not lost
    }

    /// In a task of its own, which a change to the form (ending the wait) does not cancel half way.
    private func save() {
        let form = edit.form
        Task { await tasks.save(form) }
    }
}

/// A date of its own for a reminder: a calendar in a drawer. Swiping it down leaves the date as it was; Done (at the right of the bar) gives the one picked.
private struct ReminderDateCalendar: View {
    @State private var date: Date
    let done: (Date) -> Void

    init(date: Date, done: @escaping (Date) -> Void) {
        _date = State(initialValue: date)
        self.done = done
    }

    var body: some View {
        NavigationStack {
            DatePicker("Date", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(.horizontal)
                .navigationTitle("Date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { done(date) } }
                }
                .sheetCloseButton()
        }
        .threeQuarterSheet()
    }
}
