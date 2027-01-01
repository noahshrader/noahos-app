import SwiftUI

/// The person's Apple Reminders by day (`TasksModel`, the Mac's own model): check one off, change its title, date, repeat or notes,
/// add one (by tapping the day's heading), swipe one to the right (all the way: done; or to its details) or to the left (delete it), or hold one and drag it
/// to another place or day. Above the days, a section of the goals check's suggested tasks (`TaskHeading`, `SuggestionRow`), laid out as a day is.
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
            .paperPage()
            .toolbar { SearchToolbarItem() }
            .navigationTitle(RightSidebarTab.tasks.title)
        }
        .task { await tasks.start() }
    }
}

private struct TaskList: View {
    @Environment(TasksModel.self) private var tasks
    @Environment(\.accentSolid) private var accentSolid
    /// The reminder whose details are up.
    @State private var editing: Reminder?
    /// The title being written in place, and whose it is: kept here, not in the row, so that the details can be brought up with it kept.
    @State private var inline: InlineEdit?
    /// The headings rolled up, which stay so the next time (`CollapsedSections`).
    @State private var collapsed = CollapsedSections.load()
    /// Whether the suggestions are rolled up under their heading, as they start (not kept, as a day's are).
    @State private var suggestionsCollapsed = true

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
            let suggestions = tasks.shownSuggestions
            let lines = TaskLine.lines(of: tasks.sections, suggestions: suggestions, suggestionsCollapsed: suggestionsCollapsed, draft: tasks.draft, collapsed: collapsed)
            let cards = TaskLine.cardPlaces(in: lines)
            ForEach(lines) { line in
                switch line {
                case .suggestionsHeading:
                    let toggle = { withAnimation { suggestionsCollapsed.toggle() } }
                    TaskHeading(title: "Suggestions", detail: "\(suggestions.count)", color: .secondary, isCollapsed: suggestionsCollapsed,
                                hint: suggestionsCollapsed ? "Shows the suggested tasks" : "Hides the suggested tasks", tap: toggle, fold: toggle)
                        .noRowFill()
                        .listRowInsets(.listRowSides)
                        .listRowSeparator(.hidden)
                case .suggestion(let suggestion):
                    SuggestionRow(suggestion: suggestion)
                        .noRowFill()
                        .swipeActions(edge: .leading) {
                            Button("Today", systemImage: "plus") { tasks.add(suggestion, on: tasks.today) }.tint(accentSolid)
                        }
                        .swipeActions(edge: .trailing) {
                            // Not `role: .destructive`: that has the list take the row away itself, at once, while a dismissed suggestion leaves the data a moment later (the workspace's state,
                            // then `TaskSuggestionsFeed`), and the list, finding its rows fewer than its data says, aborts. The row goes when the data does; the red is the tint's.
                            Button("Dismiss", systemImage: "xmark") { tasks.dismiss(suggestion) }.destructiveTint()
                        }
                case .gap(_, let height):
                    Color.clear.frame(height: height)
                        .noRowFill()
                        .listRowInsets(.listRowSides)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                        .accessibilityHidden(true)
                case .heading(let section):
                    TaskHeading(title: section.title, detail: section.dateLabel, color: section.kind == .pastDue ? .red : .primary,
                                isCollapsed: collapsed.isCollapsed(section), canFold: !section.reminders.isEmpty,      // there is nothing to roll up in an empty day
                                hint: "Adds a reminder to this day", tap: { startDraft(in: section) },
                                fold: { withAnimation { collapsed.toggle(section, among: tasks.sections) } })
                        .noRowFill()
                        .listRowInsets(.listRowSides)
                        .listRowSeparator(.hidden)
                case .reminder(let reminder):
                    TaskRow(reminder: reminder, isEditing: inline?.id == reminder.id, text: inlineText(of: reminder),
                            begin: { beginWriting(reminder) }, end: { endInline(of: reminder.id) })
                        .swipeActions(edge: .leading) {      // short or long, a swipe brings up the details
                            Button("Details", systemImage: "info.circle") { showDetails(of: reminder) }.tint(.blue)
                        }
                        .swipeActions(edge: .trailing) { DeleteButton { tasks.delete(reminder.id) } }
                        .todayCard(cards[line.id])
                case .draft(let draft):
                    DraftRow(draft: draft).id(draft.id).moveDisabled(true)
                        .todayCard(cards[line.id])
                case .room(let section):
                    SectionRoom { startDraft(in: section) }
                        .noRowFill()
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
        .onChange(of: collapsed) { collapsed.save() }
        .onDisappear { tasks.finishDraft() }   // a new reminder does not wait for the person to come back to the tab
        .reminderSheets(editing: $editing)
        #if DEBUG
        .opensDebugReminderDetails(of: tasks, in: $editing)
        .onAppear { if CommandLine.arguments.contains("-devSuggestionsOpen") { suggestionsCollapsed = false } }      // the suggestions open, for a screenshot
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
        guard let index = from.first, let heading = lines[..<destination].last(where: \.isHeading), case .heading(let section) = heading else { return }
        let before = lines[destination...].prefix { !$0.isHeading }.lazy.compactMap(\.reminderID).first
        switch lines[index] {
        case .reminder(let moving): tasks.drop(moving.id, in: section.id, before: before)
        case .suggestion(let suggestion): tasks.drop(suggestion.dragID, in: section.id)      // added to that day
        default: break
        }
    }
}

/// A reminder's title as it is being written in place.
private struct InlineEdit {
    let id: String
    var text: String
}

private extension View {
    /// The row as part of Today's card at `place` (nil: not in it): the pinned notes' card (`cardRow`), in the tint of This Week's card.
    func todayCard(_ place: TaskLine.CardPlace?) -> some View {
        cardRow(place?.index ?? 0, of: place?.count ?? 0, when: place != nil, tint: SectionCard.tint)
            .modifier(NoRowFillUnlessCard(isCard: place != nil))
    }

    /// No fill of the row's own, in any theme: a plain list's row is the system's white, which the page does not show through.
    func noRowFill() -> some View { listRowBackground(Color.clear) }
}

/// A row of the list that is not part of Today's card has no fill (`noRowFill`); a card's has the card's.
private struct NoRowFillUnlessCard: ViewModifier {
    let isCard: Bool
    @ViewBuilder func body(content: Content) -> some View { if isCard { content } else { content.noRowFill() } }
}

/// A line of the list: the suggestions' heading or a suggestion, the room under them, a day's heading, a reminder, the new one being typed, or the room that ends a day.
private enum TaskLine: Identifiable {
    case suggestionsHeading
    case suggestion(TaskSuggestion)
    /// Room of `height`, named by `id`: under the suggestions, the room a day leaves after it.
    case gap(id: String, height: CGFloat)
    case heading(ReminderSection)
    case reminder(Reminder)
    case draft(TasksModel.Draft)
    case room(ReminderSection)

    var id: String {
        switch self {
        case .suggestionsHeading: "suggestions"
        case .suggestion(let suggestion): suggestion.dragID
        case .gap(let id, _): id
        case .heading(let section): "heading:" + section.id
        case .reminder(let reminder): reminder.id
        case .draft(let draft): draft.id.uuidString
        case .room(let section): "room:" + section.id
        }
    }

    var isHeading: Bool { if case .heading = self { true } else { false } }
    var reminderID: String? { if case .reminder(let reminder) = self { reminder.id } else { nil } }

    /// The suggestions under their heading, where there are any (the heading alone while they are rolled up), as a day's reminders are, with the room a day ends with; then each day's heading, then, unless it is rolled up, its reminders, with the draft, if it is in
    /// that day, after the reminder it goes under (at the end if that one is not there), and last the day's room.
    static func lines(of sections: [ReminderSection], suggestions: [TaskSuggestion], suggestionsCollapsed: Bool, draft: TasksModel.Draft?, collapsed: CollapsedSections) -> [TaskLine] {
        let open: [TaskLine] = suggestionsCollapsed ? [] : suggestions.map(TaskLine.suggestion)
        var lines: [TaskLine] = suggestions.isEmpty ? [] : [.suggestionsHeading] + open + [.gap(id: "suggestions-below", height: HeadingRowRoom.afterSection)]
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

    /// Where each line of Today's reminders (and the draft among them) is in the card they are drawn as; the other days' lines, and the suggestions, are not in the result.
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
            case .suggestionsHeading, .suggestion, .gap: close()
            case .heading(let section): close(); inToday = section.kind == .today
            case .reminder, .draft: if inToday { run.append(line.id) }
            case .room: close(); inToday = false
            }
        }
        close()
        return places
    }
}

/// A heading of the list, a day's (or month's) or the suggestions' (`FoldableHeader`): its title in `color` and, a little way after it, a note in a step lighter (a day's date, how many suggestions
/// there are), with the room a list's header has above and below it (`HeadingRowRoom`). Tapping the heading, or that room, does `tap` (a day's starts a new reminder, the suggestions' rolls
/// them up); the chevron rolls what is under it up (`fold`), when there is anything (`canFold`).
private struct TaskHeading: View {
    let title: String
    let detail: String?
    let color: Color
    let isCollapsed: Bool
    var canFold = true
    let hint: String
    let tap: () -> Void
    let fold: () -> Void

    var body: some View {
        FoldableHeader(name: title, isCollapsed: isCollapsed, canFold: canFold, hasRule: true, hint: hint, tap: tap, fold: fold) {
            Text(title).sidebarHeadingFont().foregroundStyle(color)
            if let detail { Text(detail).themedFont(.subheadline).foregroundStyle(.secondary) }
        }
        .padding(.top, HeadingRowRoom.above).padding(.bottom, HeadingRowRoom.below)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)      // the room round the heading; the heading's own buttons take the taps on them
    }
}

/// A suggested task, laid out as a reminder is: a circle, its title and, under it, its notes. A tap offers the days to add it to, and Dismiss; a swipe to the right adds it to today and one to the left dismisses
/// it; held down, it can be dragged into a day, as a reminder is.
private struct SuggestionRow: View {
    let suggestion: TaskSuggestion
    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography

    var body: some View {
        Menu {
            Section("Add to") {
                ForEach(tasks.suggestionDays) { section in
                    Button(section.title) { tasks.add(suggestion, to: section) }
                }
            }
            Button("Dismiss", systemImage: "xmark", role: .destructive) { tasks.dismiss(suggestion) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "circle").font(.title3.weight(typography.checkboxWeight.swiftUIWeight)).foregroundStyle(Color(Palette.secondaryLabel)).centredOnTitleLine()      // the label's own colours, not the menu's tint
                VStack(alignment: .leading) {
                    Text(suggestion.title).foregroundStyle(Color(Palette.label))
                    if !suggestion.notes.isEmpty { Text(suggestion.notes).themedFont(.subheadline).foregroundStyle(Color(Palette.secondaryLabel)).lineLimit(1) }
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }      // the row's rule starts where the title does, as a reminder's
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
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
    @Environment(\.accentTint) private var accentTint

    private var isSaving: Bool { tasks.savingIDs.contains(reminder.id) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button { tasks.toggle(reminder.id) } label: {
                Image(systemName: reminder.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(typography.checkboxWeight.swiftUIWeight))
                    .foregroundStyle(reminder.isCompleted ? accentTint : Color.secondary)
            }
            .buttonStyle(.plain)
            .centredOnTitleLine()
            .accessibilityLabel(reminder.isCompleted ? "Mark as not done" : "Mark as done")
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading) {
                    title
                    if !reminder.notes.isEmpty { Text(reminder.notes).themedFont(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    if reminder.isRecurring { Image(systemName: "arrow.trianglehead.2.clockwise").accessibilityLabel("Repeats") }
                    if let time = reminder.due.time { Text(time.formatted) }
                }
                .themedFont(.subheadline).foregroundStyle(.secondary)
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
            Image(systemName: "circle").font(.title3.weight(typography.checkboxWeight.swiftUIWeight)).foregroundStyle(.secondary).centredOnTitleLine()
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
        EmptyState(title: RemindersAccessCopy.title(denied: denied), systemImage: "checklist") {
            Text(RemindersAccessCopy.message(denied: denied))
        } actions: {
            if denied {
                Button(RemindersAccessCopy.openSettingsTitle) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            } else {
                Button(RemindersAccessCopy.allowTitle) { Task { await tasks.requestAccess() } }.buttonStyle(.borderedProminent)
            }
        }
    }
}
