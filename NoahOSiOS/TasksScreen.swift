import SwiftUI

/// The person's Apple Reminders by day (`TasksModel`, the Mac's own model): check one off, change its title, date, repeat or notes,
/// add one (by tapping the day's heading), swipe one to the right (all the way: done; or to its details) or to the left (delete it), or hold one and drag it
/// to another place or day. Days with nothing due are left out, except today.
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
            .toolbar { SearchToolbarItem() }
            .navigationTitle(RightSidebarTab.tasks.title)
        }
        .task { await tasks.start() }
    }
}

private struct TaskList: View {
    @Environment(TasksModel.self) private var tasks
    /// The reminder whose details are up.
    @State private var editing: Reminder?
    /// The title being written in place, and whose it is: kept here, not in the row, so that the details can be brought up with it kept.
    @State private var inline: InlineEdit?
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
                }
            }
            // Every day and month, as on the Mac, as one run of rows with the days' headings among them, so that the list's own reordering (a
            // reminder held down lifts) can take a reminder from one day to another: sections each have their own, and a list takes no drop
            // from a drag that started in it. Headings can be moved too (`moveDisabled` would stop a row being let go where one is, which is the only
            // place under a day with nothing in it, and the end of every day); one that is moved goes back (`move`), as does a day's room.
            let lines = TaskLine.lines(of: tasks.sections, draft: tasks.draft, collapsed: collapsed)
            let cards = TaskLine.cardPlaces(in: lines)
            ForEach(lines) { line in
                switch line {
                case .heading(let section):
                    SectionHeader(section: section, isCollapsed: collapsed.isCollapsed(section),
                                  toggle: { withAnimation { collapsed.toggle(section, among: tasks.sections) } },
                                  addReminder: { startDraft(in: section) })
                        .listRowInsets(.listRowSides)
                        .listRowSeparator(.hidden)
                case .reminder(let reminder):
                    TaskRow(reminder: reminder, isEditing: inline?.id == reminder.id, text: inlineText(of: reminder),
                            begin: { beginWriting(reminder) }, end: { endInline(of: reminder.id) })
                        .swipeActions(edge: .leading) {      // short or long, a swipe brings up the details
                            Button("Details", systemImage: "info.circle") { showDetails(of: reminder) }.tint(.blue)
                        }
                        .swipeActions(edge: .trailing) { Button("Delete", systemImage: "trash", role: .destructive) { tasks.delete(reminder.id) } }
                        .todayCard(cards[line.id])
                case .draft(let draft):
                    DraftRow(draft: draft).id(draft.id).moveDisabled(true)
                        .todayCard(cards[line.id])
                case .room(let section):
                    SectionRoom { startDraft(in: section) }
                        .listRowInsets(.listRowSides)
                        .listRowSeparator(.hidden)
                }
            }
            .onMove { from, to in move(from, to: to, in: lines) }
        }
        .listStyle(.plain)
        .background { KeyboardHolderView().frame(width: 1, height: 1) }
        .environment(\.defaultMinListRowHeight, 0)
        .scrollDismissesKeyboard(.interactively)      // the way out of writing a title is swiping the keyboard down; a tap on another title only moves the writing there
        .refreshable { await tasks.refresh() }
        .onChange(of: collapsed) { collapsed.save() }
        .onDisappear { tasks.finishDraft() }   // a new reminder does not wait for the person to come back to the tab
        .reminderSheets(editing: $editing)
        #if DEBUG
        .task {      // `-devDetails` brings up the first reminder's details (`-devLongTitle`: under a name of several lines), which a swipe does
            guard CommandLine.arguments.contains("-devDetails") else { return }
            try? await Task.sleep(for: .seconds(1))
            guard var first = tasks.sections.flatMap(\.reminders).first else { return }
            if CommandLine.arguments.contains("-devLongTitle") { first.title = "A task whose name is long enough to take three lines of the sheet's title, which must show whole" }
            editing = first
        }
        .onAppear { TaskTitleScenario.beginEditing = { title in      // what a tap on the row does, for `-devTaskTitle`
            guard let reminder = tasks.sections.flatMap(\.reminders).first(where: { $0.title == title }) else { return false }
            beginWriting(reminder)
            return true
        } }
        #endif
    }

    /// Starts writing this reminder's title, where it is: the one being written is kept, and the keyboard stays up on its way from one to the other.
    private func beginWriting(_ reminder: Reminder) {
        KeyboardHolder.hold()
        endInline()
        inline = InlineEdit(id: reminder.id, text: reminder.title)
    }

    /// A new reminder in a day: its heading unrolled, a line for it, and the keyboard kept up if a title had it.
    private func startDraft(in section: ReminderSection) {
        KeyboardHolder.hold()
        collapsed.expand(section)
        tasks.beginDraft(in: section)
    }

    private func inlineText(of reminder: Reminder) -> Binding<String> {
        Binding { inline?.id == reminder.id ? inline?.text ?? reminder.title : reminder.title } set: { inline?.text = $0 }
    }

    /// Keeps the title written in place (`TasksModel.rename` drops an empty one and one that is unchanged).
    private func endInline() {
        guard let edit = inline else { return }
        inline = nil
        tasks.rename(edit.id, to: edit.text)
    }

    /// `endInline` for the title of this reminder, if it is the one being written: a title let go of late (its text view loses the keyboard to the one a tap
    /// moved the writing to) must not end the one that has it now.
    private func endInline(of id: String) { if inline?.id == id { endInline() } }

    /// Brings the details up, which are the reminder's as a title being written now has it: it is kept (and the keyboard put away) first.
    private func showDetails(of reminder: Reminder) {
        endInline()
        editing = tasks.reminder(reminder.id)
    }

    /// A reminder moved in the list: into the day whose heading is above where it was let go (`TasksModel.drop`, as a drop on the Mac),
    /// before the reminder that follows there, or at the end of that day. A day that takes no drop (Past Due), and a heading moved, are left
    /// where they were.
    private func move(_ from: IndexSet, to destination: Int, in lines: [TaskLine]) {
        guard let index = from.first, case .reminder(let moving) = lines[index],
              let heading = lines[..<destination].last(where: \.isHeading), case .heading(let section) = heading else { return }
        let before = lines[destination...].prefix { !$0.isHeading }.lazy.compactMap(\.reminderID).first
        tasks.drop(moving.id, in: section.id, before: before)
    }
}

/// A reminder's title as it is being written in place.
private struct InlineEdit {
    let id: String
    var text: String
}

private extension View {
    /// The row as part of Today's card at `place` (nil: not in it): the pinned notes' card (`cardRow`), in the tint of the Week's Focus card.
    func todayCard(_ place: TaskLine.CardPlace?) -> some View {
        cardRow(place?.index ?? 0, of: place?.count ?? 0, when: place != nil, fill: SectionCard.tint)
    }
}

/// A line of the list: a day's heading, a reminder, the new one being typed, or the room that ends a day.
private enum TaskLine: Identifiable {
    case heading(ReminderSection)
    case reminder(Reminder)
    case draft(TasksModel.Draft)
    case room(ReminderSection)

    var id: String {
        switch self {
        case .heading(let section): "heading:" + section.id
        case .reminder(let reminder): reminder.id
        case .draft(let draft): draft.id.uuidString
        case .room(let section): "room:" + section.id
        }
    }

    var isHeading: Bool { if case .heading = self { true } else { false } }
    var reminderID: String? { if case .reminder(let reminder) = self { reminder.id } else { nil } }

    /// Each day's heading, then, unless it is rolled up, its reminders, with the draft, if it is in that day, after the reminder it goes under
    /// (at the end if that one is not there), and last the day's room.
    static func lines(of sections: [ReminderSection], draft: TasksModel.Draft?, collapsed: CollapsedSections) -> [TaskLine] {
        var lines: [TaskLine] = []
        for section in sections {
            lines.append(.heading(section))
            if !collapsed.isCollapsed(section) {
                let draft = draft?.sectionID == section.id ? draft : nil
                for reminder in section.reminders {
                    lines.append(.reminder(reminder))
                    if let draft, draft.afterID == reminder.id { lines.append(.draft(draft)) }
                }
                if let draft, !section.reminders.contains(where: { $0.id == draft.afterID }) { lines.append(.draft(draft)) }
            }
            lines.append(.room(section))
        }
        return lines
    }

    /// Where a line is in Today's card.
    struct CardPlace {
        let index: Int, count: Int
    }

    /// Where each line of Today's reminders (and the draft among them) is in the one card they are drawn as; the other days' lines are not in the result.
    static func cardPlaces(in lines: [TaskLine]) -> [String: CardPlace] {
        var places: [String: CardPlace] = [:]
        var run: [String] = []
        var inToday = false
        func close() {
            for (index, id) in run.enumerated() { places[id] = CardPlace(index: index, count: run.count) }
            run = []
        }
        for line in lines {
            switch line {
            case .heading(let section): close(); inToday = section.kind == .today
            case .reminder, .draft: if inToday { run.append(line.id) }
            case .room: close(); inToday = false
            }
        }
        close()
        return places
    }
}

/// A day's (or month's) heading (`FoldableHeader`), its date a little way after it, with the room a list's header has above and below it
/// (`HeadingRowRoom`). Tapping the heading, or that room, starts a new reminder in that day; the chevron rolls the day up.
private struct SectionHeader: View {
    let section: ReminderSection
    let isCollapsed: Bool
    let toggle: () -> Void
    let addReminder: () -> Void

    var body: some View {
        FoldableHeader(name: section.title, isCollapsed: isCollapsed, canFold: !section.reminders.isEmpty,      // there is nothing to roll up in an empty day
                       hasRule: true, hint: "Adds a reminder to this day", tap: addReminder, fold: toggle) {
            Text(section.title).font(.sidebarHeading).foregroundStyle(section.kind == .pastDue ? Color.red : Color.primary)
            if let date = section.dateLabel { Text(date).font(.subheadline).foregroundStyle(.secondary) }      // a step lighter than the heading (Past Due, which is red, has no date)
        }
        .padding(.top, HeadingRowRoom.above).padding(.bottom, HeadingRowRoom.below)
        .contentShape(Rectangle())
        .onTapGesture(perform: addReminder)      // the room round the heading; the heading's own buttons take the taps on them
    }
}

/// The room that ends a day, under its last reminder (or its heading), before the next day's heading: a tap there starts a new reminder at the
/// end of the day, as a tap on its heading does.
private struct SectionRoom: View {
    let addReminder: () -> Void

    var body: some View {
        Color.clear
            .frame(height: HeadingRowRoom.afterSection)
            .contentShape(Rectangle())
            .onTapGesture(perform: addReminder)
            .accessibilityHidden(true)      // the heading is the way to it that is read out
    }
}

/// A reminder: its circle completes it, and a tap on the rest of the row writes its title where it is (Return, or swiping the keyboard down, keeps it).
private struct TaskRow: View {
    let reminder: Reminder
    let isEditing: Bool
    @Binding var text: String
    let begin: () -> Void
    let end: () -> Void
    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography

    private var isSaving: Bool { tasks.savingIDs.contains(reminder.id) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button { tasks.toggle(reminder.id) } label: {
                Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(typography.checkboxWeight.swiftUIWeight))
                    .foregroundStyle(reminder.isCompleted ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reminder.isCompleted ? "Mark as not done" : "Mark as done")
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    title
                    if !reminder.notes.isEmpty { Text(reminder.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    if reminder.isRecurring { Image(systemName: "arrow.trianglehead.2.clockwise").accessibilityLabel("Repeats") }
                    if let time = reminder.due.time { Text(time.formatted) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { if !isEditing { begin() } }
            .accessibilityAddTraits(isEditing ? [] : .isButton)
        }
        .opacity(isSaving ? 0.6 : 1)
        .disabled(isSaving)
    }

    private var title: some View {
        ReminderTitleField(text: $text, isEditing: isEditing, isCompleted: reminder.isCompleted, end: end)
    }
}

/// The line a new reminder is typed on. Return or leaving it (touching anything else, which does nothing more) keeps it; an empty
/// one is dropped. Each draft has a line of its own (`.id(draft.id)`): one that lets go late must not act for the next.
private struct DraftRow: View {
    let draft: TasksModel.Draft
    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "circle").font(.title3.weight(typography.checkboxWeight.swiftUIWeight)).foregroundStyle(.secondary)
            ReminderTitleField(text: tasks.titleBinding(for: draft), placeholder: "New reminder", end: { tasks.commitDraft(draft.id) })
        }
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
    var form: ReminderForm
    var dateChoice = ReminderDateChoice()

    init(_ reminder: Reminder) { form = ReminderForm(reminder: reminder) }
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
                } header: {
                    // The reminder's name, in the size of a note's title (the form never edits it): the first section's heading, so it is not a row
                    // with a shape of its own to cut a long name off, and it scrolls away with the rest. `SheetTitle` puts it where the Progress sheets' is.
                    SheetTitle(reminder.title, inForm: true)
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
