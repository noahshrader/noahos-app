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

private struct TaskList: View {
    @Environment(TasksModel.self) private var tasks
    @State private var editing: Reminder?

    var body: some View {
        List {
            if let message = tasks.message {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Label(message, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                        Spacer(minLength: 8)
                        Button("Dismiss", systemImage: "xmark") { tasks.message = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(tasks.sections) { section in   // every day and month, as on the Mac
                Section {
                    ForEach(section.reminders) { reminder in
                        TaskRow(reminder: reminder, edit: { editing = reminder })
                            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { tasks.delete(reminder.id) } }
                        if let draft = tasks.draft, draft.sectionID == section.id, draft.afterID == reminder.id { DraftRow(draft: draft).id(draft.id) }
                    }
                    if let draft = tasks.draft, draft.sectionID == section.id, !section.reminders.contains(where: { $0.id == draft.afterID }) { DraftRow(draft: draft).id(draft.id) }
                } header: {
                    SectionHeader(section: section)
                }
            }
        }
        .refreshable { await tasks.refresh() }
        .onDisappear { tasks.finishDraft() }   // a new reminder does not wait for the person to come back to the tab
        .sheet(item: $editing) { ReminderSheet(reminder: $0) }
    }

}

/// A day's (or month's) heading: the sidebar's own heading style, flush with the title above, and its date, muted, at the far right.
/// Tapping it starts a new reminder in that day.
private struct SectionHeader: View {
    let section: ReminderSection
    @Environment(TasksModel.self) private var tasks

    var body: some View {
        Button { tasks.beginDraft(in: section) } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(section.title).font(.sidebarHeading).foregroundStyle(section.kind == .pastDue ? Color.red : Color.primary)
                Spacer(minLength: 8)
                if let date = section.dateLabel { Text(date).font(.subheadline).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adds a reminder to this day")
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

/// A reminder's details in a sheet: its title, list, date and time, how it repeats and its notes. Nothing changes until Save, and only
/// what was changed is sent (`ReminderForm`, the Mac's own).
private struct ReminderSheet: View {
    let reminder: Reminder
    @Environment(TasksModel.self) private var tasks
    @Environment(\.dismiss) private var dismiss
    @State private var form: ReminderForm

    init(reminder: Reminder) {
        self.reminder = reminder
        _form = State(initialValue: ReminderForm(reminder: reminder))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Title", text: $form.title) }
                Section {
                    Picker("List", selection: $form.listID) {
                        if let own = reminder.list, !tasks.lists.contains(own) { Text(own.name).tag(own.id) }
                        ForEach(tasks.lists) { Text($0.name).tag($0.id) }
                    }
                    DatePicker("Date", selection: $form.date, displayedComponents: .date)
                    Toggle("Time", isOn: $form.hasTime)
                    if form.hasTime { DatePicker("Time", selection: $form.time, displayedComponents: .hourAndMinute) }
                }
                Section {
                    Picker("Repeat", selection: $form.repetition) {
                        Text("Never").tag(ReminderForm.Repetition.never)
                        ForEach(RepeatFrequency.allCases, id: \.self) { Text($0.adverb).tag(ReminderForm.Repetition.every($0)) }
                        if reminder.repeatRule?.isCustom == true { Text("Custom").tag(ReminderForm.Repetition.custom) }
                    }
                    if let frequency = form.repetition.frequency { ReminderRepeatOptions(form: $form, frequency: frequency) }
                }
                Section("Notes") { TextField("Notes", text: $form.notes, axis: .vertical).lineLimit(3...8) }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let change = form.change
        dismiss()
        Task { await tasks.edit(reminder.id, change) }
    }
}
