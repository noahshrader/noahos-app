import SwiftUI

/// The person's Apple Reminders by day (`TasksModel`, the Mac's own model): check one off, change its title, date, repeat or notes,
/// add one (by tapping the day's heading), delete one. Days with nothing due are left out, except today.
struct TasksScreen: View {
    @Environment(TasksModel.self) private var tasks

    var body: some View {
        NavigationStack {
            Group {
                switch tasks.access {
                case .granted: TaskList()
                case .notDetermined: AccessNotice(denied: false)
                case .denied: AccessNotice(denied: true)
                }
            }
            .phoneTabBar()
            .navigationTitle(RightSidebarTab.tasks.title)
            .toolbar {
                if tasks.access == .granted {
                    ToolbarItem(placement: .topBarTrailing) {
                        if tasks.isSyncing { ProgressView() } else { Button("Sync with Reminders", systemImage: "arrow.clockwise") { Task { await tasks.refresh() } } }
                    }
                }
            }
        }
        .task { await tasks.start() }
    }
}

/// What the reminders of a day are set on: the grey of a card, on the page's own background (the notes' background), where the grouped
/// list's own is white on grey.
private enum TaskCards {
    static let fill = Color(uiColor: .secondarySystemBackground)
}

private struct TaskList: View {
    @Environment(TasksModel.self) private var tasks
    @State private var editing: Reminder?
    /// The headings rolled up, which stay so the next time (`CollapsedSections`).
    @State private var collapsed = CollapsedSections.load()

    var body: some View {
        List {
            if let message = tasks.message {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Label(message, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                        Spacer(minLength: 8)
                        Button("Dismiss", systemImage: "xmark") { tasks.message = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                    .listRowBackground(TaskCards.fill)
                }
            }
            ForEach(tasks.sections) { section in   // every day and month, as on the Mac
                Section {
                    if !collapsed.isCollapsed(section) {
                        ForEach(section.reminders) { reminder in
                            TaskRow(reminder: reminder, edit: { editing = reminder })
                                .listRowBackground(TaskCards.fill)
                                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { tasks.delete(reminder.id) } }
                            if let draft = tasks.draft, draft.sectionID == section.id, draft.afterID == reminder.id { DraftRow(draft: draft).id(draft.id).listRowBackground(TaskCards.fill) }
                        }
                        if let draft = tasks.draft, draft.sectionID == section.id, !section.reminders.contains(where: { $0.id == draft.afterID }) { DraftRow(draft: draft).id(draft.id).listRowBackground(TaskCards.fill) }
                    }
                } header: {
                    SectionHeader(section: section, isCollapsed: collapsed.isCollapsed(section),
                                  toggle: { withAnimation { collapsed.toggle(section, among: tasks.sections) } },
                                  addReminder: { collapsed.expand(section); tasks.beginDraft(in: section) })
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemBackground))      // the notes' own, and the reminders are the cards on it
        .refreshable { await tasks.refresh() }
        .onChange(of: collapsed) { collapsed.save() }
        .onDisappear { tasks.finishDraft() }   // a new reminder does not wait for the person to come back to the tab
        .reminderSheets(editing: $editing)
    }

}

/// A day's (or month's) heading: the sidebar's own heading style, flush with the title above, its date a little way after it, and at the
/// far right a chevron that rolls the section up or opens it. Tapping the heading starts a new reminder in that day.
private struct SectionHeader: View {
    let section: ReminderSection
    let isCollapsed: Bool
    let toggle: () -> Void
    let addReminder: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: addReminder) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(section.title).font(.sidebarHeading).foregroundStyle(section.kind == .pastDue ? Color.red : Color.primary)
                    if let date = section.dateLabel { Text(date).font(.subheadline) }      // the heading's own colour
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Adds a reminder to this day")
            if !section.reminders.isEmpty {      // there is nothing to roll up in an empty day
                Button(action: toggle) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))     // the size of the sidebar's own chevron (UIKit's outline disclosure)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .offset(x: isCollapsed ? 1 : 0)       // where the sidebar's own chevron rests when it points right
                        .frame(width: 44, alignment: .trailing)
                        .frame(maxHeight: .infinity)      // as tall as the heading, never taller: the row is the heading's own height
                        .padding(.trailing, -1)       // measured against the sidebar's own: the same size, weight, colour and distance from the edge
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "Show \(section.title)" : "Hide \(section.title)")
            }
        }
        .textCase(nil)
        .listRowInsets(.sidebarHeading)
    }
}

/// A reminder: its circle completes it, and the rest of the row opens its details.
private struct TaskRow: View {
    let reminder: Reminder
    let edit: () -> Void
    @Environment(TasksModel.self) private var tasks

    private var isSaving: Bool { tasks.savingIDs.contains(reminder.id) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button { tasks.toggle(reminder.id) } label: {
                Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(reminder.isCompleted ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reminder.isCompleted ? "Mark as not done" : "Mark as done")
            Button(action: edit) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reminder.title).strikethrough(reminder.isCompleted).foregroundStyle(reminder.isCompleted ? Color.secondary : Color.primary)
                        if !reminder.notes.isEmpty { Text(reminder.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        if reminder.isRecurring { Image(systemName: "arrow.trianglehead.2.clockwise").accessibilityLabel("Repeats") }
                        if let time = reminder.due.time { Text(time.formatted) }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .opacity(isSaving ? 0.6 : 1)
        .disabled(isSaving)
    }
}

/// The line a new reminder is typed on. Return or leaving it (touching anything else, which does nothing more) keeps it; an empty
/// one is dropped. Each draft has a line of its own (`.id(draft.id)`): one that lets go late must not act for the next.
private struct DraftRow: View {
    let draft: TasksModel.Draft
    @Environment(TasksModel.self) private var tasks
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle").font(.title3).foregroundStyle(.secondary)
            TextField("New reminder", text: tasks.titleBinding(for: draft))
                .focused($isEditing)
                .endsEditingOnTouchOutside(isEditing)
                .submitLabel(.done)
                .onSubmit { tasks.commitDraft(draft.id) }
        }
        .onAppear { isEditing = true }
        .onChange(of: isEditing) { _, editing in if !editing { tasks.commitDraft(draft.id) } }
    }
}

/// What stands in for the days until the person has let the app into their reminders.
private struct AccessNotice: View {
    let denied: Bool
    @Environment(TasksModel.self) private var tasks
    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label(denied ? "Reminders Is Turned Off" : "Show Your Reminders Here", systemImage: "checklist")
        } description: {
            Text(denied ? "Allow NoahOS to use Reminders in Settings." : "NoahOS reads and changes your reminders in the Reminders app. Nothing leaves your devices except through iCloud.")
        } actions: {
            if denied {
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            } else {
                Button("Allow Access") { Task { await tasks.requestAccess() } }.buttonStyle(.borderedProminent)
            }
        }
    }
}

/// What is being changed in a reminder's details: the form, and what its Date menu has chosen.
private struct ReminderDetailsEdit {
    let reminder: Reminder
    var form: ReminderForm
    var dateChoice = ReminderDateChoice()

    init(_ reminder: Reminder) {
        self.reminder = reminder
        form = ReminderForm(reminder: reminder)
    }
}

extension View {
    /// A reminder's details in a sheet, and, for a date of its own, a calendar in its place: the details roll down, the calendar comes up,
    /// and when it is cancelled or done it rolls down and the details come back up, with the date it was given if it was done.
    fileprivate func reminderSheets(editing reminder: Binding<Reminder?>) -> some View {
        modifier(ReminderSheets(reminder: reminder))
    }
}

private struct ReminderSheets: ViewModifier {
    enum Step: Identifiable { case details, calendar; var id: Self { self } }

    @Binding var reminder: Reminder?
    @State private var edit: ReminderDetailsEdit?
    /// The sheet that is up. Changing it takes the one that is up down and brings the other up as soon as it is down.
    @State private var shown: Step?

    func body(content: Content) -> some View {
        content
            .onChange(of: reminder?.id) { _, id in
                guard let reminder, id != nil, edit == nil else { return }
                edit = ReminderDetailsEdit(reminder)
                shown = .details
            }
            .sheet(item: sheet, onDismiss: dismissed) { step in
                if let current = Binding($edit) {
                    switch step {
                    case .details:
                        ReminderSheet(edit: current, pickDate: { shown = .calendar }, close: { shown = nil })
                    case .calendar:
                        ReminderDateCalendar(date: current.wrappedValue.form.date,
                                             done: { date in edit?.form.date = date; shown = .details },
                                             cancel: cancelDate)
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

    /// Once the details have gone down for good, there is nothing being edited.
    private func dismissed() {
        guard shown == nil else { return }
        edit = nil
        reminder = nil
    }
}

/// A reminder's details: its title, list, date and time, how it repeats and its notes. Nothing changes until Save, and only what was
/// changed is sent (`ReminderForm`, the Mac's own).
private struct ReminderSheet: View {
    @Binding var edit: ReminderDetailsEdit
    /// Brings up the calendar for a date of its own.
    let pickDate: () -> Void
    let close: () -> Void
    @Environment(TasksModel.self) private var tasks
    /// The days and months the date can be chosen from by name: those the Tasks view is made of.
    private var destinations: [ReminderDestination] { ReminderSchedule.destinations(today: tasks.today) }

    var body: some View {
        let reminder = edit.reminder
        NavigationStack {
            Form {
                Section { TextField("Title", text: $edit.form.title) }
                Section {
                    Picker("List", selection: $edit.form.listID) {
                        if let own = reminder.list, !tasks.lists.contains(own) { Text(own.name).tag(own.id) }
                        ForEach(tasks.lists) { Text($0.name).tag($0.id) }
                    }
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
                }
                Section {
                    Picker("Repeat", selection: $edit.form.repetition) {
                        Text("Never").tag(ReminderForm.Repetition.never)
                        ForEach(RepeatFrequency.allCases, id: \.self) { Text($0.adverb).tag(ReminderForm.Repetition.every($0)) }
                        if reminder.repeatRule?.isCustom == true { Text("Custom").tag(ReminderForm.Repetition.custom) }
                    }
                    if let frequency = edit.form.repetition.frequency { ReminderRepeatOptions(form: $edit.form, frequency: frequency) }
                }
                Section("Notes") { TextField("Notes", text: $edit.form.notes, axis: .vertical).lineLimit(3...8) }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let (id, change) = (edit.reminder.id, edit.form.change)
        close()
        Task { await tasks.edit(id, change) }
    }
}

/// A date of its own for a reminder: a calendar in a drawer. Cancel leaves the date as it was; Done gives the one picked.
private struct ReminderDateCalendar: View {
    @State private var date: Date
    let done: (Date) -> Void
    let cancel: () -> Void

    init(date: Date, done: @escaping (Date) -> Void, cancel: @escaping () -> Void) {
        _date = State(initialValue: date)
        self.done = done
        self.cancel = cancel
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
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { done(date) } }
                }
        }
        .presentationDetents([.medium])
    }
}
