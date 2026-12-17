import SwiftUI

/// A reminder's details, in a popover from its row: the list, the date and time, how it repeats and its notes. Nothing changes
/// until Save, and only what was changed is sent.
struct TaskDetailsForm: View {
    let reminder: Reminder

    @Environment(TasksModel.self) private var tasks
    @Environment(\.dismiss) private var dismiss

    private enum Repetition: Hashable {
        case never, every(RepeatFrequency), custom

        var frequency: RepeatFrequency? {
            if case .every(let frequency) = self { frequency } else { nil }
        }
    }
    private enum Ending: Hashable { case never, after, on }

    @State private var listID: String
    @State private var date: Date
    @State private var hasTime: Bool
    @State private var time: Date
    @State private var repetition: Repetition
    @State private var interval: Int
    @State private var weekdays: Set<Int>
    @State private var ending: Ending
    @State private var count: Int
    @State private var endDate: Date
    @State private var notes: String

    init(reminder: Reminder) {
        self.reminder = reminder
        let calendar = Calendar.current
        _listID = State(initialValue: reminder.list?.id ?? "")
        _date = State(initialValue: reminder.day.date())
        _hasTime = State(initialValue: reminder.due.time != nil)
        _time = State(initialValue: calendar.date(bySettingHour: reminder.due.time?.hour ?? 9, minute: reminder.due.time?.minute ?? 0, second: 0, of: Date()) ?? Date())
        let rule = reminder.repeatRule
        _repetition = State(initialValue: rule.map { $0.isCustom ? .custom : .every($0.frequency) } ?? .never)
        _interval = State(initialValue: rule?.interval ?? 1)
        _weekdays = State(initialValue: rule?.weekdays ?? [])
        var ending = Ending.never, count = 10, endDate = reminder.day.adding(days: 30).date()   // what the other two start from
        switch rule?.end ?? .never {
        case .never: break
        case .after(let n): ending = .after; count = n
        case .on(let day): ending = .on; endDate = day.date()
        }
        _ending = State(initialValue: ending); _count = State(initialValue: count); _endDate = State(initialValue: endDate)
        _notes = State(initialValue: reminder.notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(reminder.title).font(.headline).lineLimit(2)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    label("List")
                    Picker("List", selection: $listID) {
                        if let own = reminder.list, !tasks.lists.contains(own) { Text(own.name).tag(own.id) }
                        ForEach(tasks.lists) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Date")
                    DatePicker("Date", selection: $date, displayedComponents: .date).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Time")
                    HStack {
                        Toggle("Time", isOn: $hasTime).labelsHidden()
                        if hasTime { DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute).labelsHidden() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Repeat")
                    Picker("Repeat", selection: $repetition) {
                        Text("Never").tag(Repetition.never)
                        ForEach(RepeatFrequency.allCases, id: \.self) { Text($0.adverb).tag(Repetition.every($0)) }
                        if reminder.repeatRule?.isCustom == true { Text("Custom").tag(Repetition.custom) }
                    }
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let frequency = repetition.frequency { repeatOptions(frequency) }

            TextField("Notes", text: $notes, axis: .vertical)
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

    @ViewBuilder private func repeatOptions(_ frequency: RepeatFrequency) -> some View {
        Stepper("Every \(interval) \(interval == 1 ? frequency.unit : frequency.unit + "s")", value: $interval, in: 1...99)
        if frequency == .weekly {
            HStack(spacing: 4) {
                ForEach(orderedWeekdays, id: \.self) { day in
                    Toggle(Calendar.current.veryShortWeekdaySymbols[day - 1], isOn: Binding(
                        get: { weekdays.contains(day) },
                        set: { if $0 { weekdays.insert(day) } else { weekdays.remove(day) } }
                    ))
                    .toggleStyle(.button).controlSize(.small)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                }
            }
        }
        Picker("End Repeat", selection: $ending) {
            Text("Never").tag(Ending.never)
            Text("After").tag(Ending.after)
            Text("On Date").tag(Ending.on)
        }
        if ending == .after { Stepper("\(count) time\(count == 1 ? "" : "s")", value: $count, in: 1...999) }
        if ending == .on { DatePicker("End Date", selection: $endDate, displayedComponents: .date) }
    }

    private var orderedWeekdays: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    /// What the form now says about repeating (`nil`: not at all). A custom rule the form cannot edit stays as it was.
    private var repeatRule: ReminderRepeat? {
        if repetition == .custom { return reminder.repeatRule }
        guard let frequency = repetition.frequency else { return nil }
        var rule = ReminderRepeat(frequency: frequency, interval: interval)
        if frequency == .weekly { rule.weekdays = weekdays }   // none means the weekday it is due, which follows the date
        switch ending {
        case .never: rule.end = .never
        case .after: rule.end = .after(count)
        case .on: rule.end = .on(CalendarDay(endDate))
        }
        return rule
    }

    private func save() {
        let calendar = Calendar.current
        var change = ReminderEdit()
        if notes != reminder.notes { change.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines) }
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        let due = ReminderDue(day: CalendarDay(date), time: hasTime ? TimeOfDay(hour: clock.hour ?? 0, minute: clock.minute ?? 0) : nil)
        if due != reminder.due { change.due = due }
        if !listID.isEmpty, listID != reminder.list?.id { change.listID = listID }
        if repeatRule != reminder.repeatRule { change.changesRepeat = true; change.repeatRule = repeatRule }
        dismiss()
        Task { await tasks.edit(reminder.id, change) }
    }
}

private extension RepeatFrequency {
    /// "Daily", as the repeat picker names it.
    var adverb: String {
        switch self { case .daily: "Daily"; case .weekly: "Weekly"; case .monthly: "Monthly"; case .yearly: "Yearly" }
    }

    /// "day", as in "every 2 days".
    var unit: String {
        switch self { case .daily: "day"; case .weekly: "week"; case .monthly: "month"; case .yearly: "year" }
    }
}
