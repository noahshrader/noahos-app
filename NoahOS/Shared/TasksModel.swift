import Foundation
import Observation

/// The Tasks view's state: the person's reminders, grouped by day (`ReminderSchedule`), kept in step with Apple Reminders.
///
/// Late reminders that do not repeat move to today by themselves, on every sync, so each day starts with what is still open.
/// There are no settings: completed reminders are shown (from today on) and new ones go to the system's default list.
///
/// A change shows at once and is then made in the store; if the store refuses it the reminder goes back as it was and `message`
/// says so. The view is brought up to date whenever the store changes (this app, Reminders, another device), when the app
/// comes forward, and when the day or the time zone changes.
@MainActor @Observable final class TasksModel {
    /// A new reminder being typed, in the place its section gives it.
    struct Draft: Identifiable, Equatable {
        let id = UUID()
        var sectionID: String
        /// The reminder it goes under; `nil` puts it at the end of the section.
        var afterID: String?
        var day: CalendarDay
        /// What has been typed so far. It is kept here, not in the line, so that a draft is never lost to the order in which a
        /// click away and the click's own action reach the model.
        var title = ""
    }

    private let backend: ReminderBackend
    private(set) var access: ReminderAccess
    private(set) var sections: [ReminderSection] = []
    private(set) var lists: [ReminderList] = []
    private(set) var defaultList: ReminderList?
    private(set) var isSyncing = false
    private(set) var today = CalendarDay(Date())
    /// The reminders being saved, which the view leaves alone until the store has answered.
    private(set) var savingIDs = Set<String>()
    var draft: Draft?
    /// What went wrong with the last change or sync, until the next one succeeds or the person dismisses it.
    var message: String?
    /// The tasks the goals check suggests, not yet used (`VaultCore.taskSuggestions`), and what is told when one is added or dismissed (`VaultCore.useSuggestion`): both
    /// set by `TaskSuggestionsFeed`.
    var suggestions: [TaskSuggestion] = []
    var suggestionUsed: (String) -> Void = { _ in }
    /// Where the device keeps whether the suggestions are rolled up under their heading.
    static let suggestionsCollapsedKey = "tasksSuggestionsCollapsed"

    /// The suggestions to show, at the top of the view: those not like a reminder there is (`TaskSuggestion.isLike`).
    var shownSuggestions: [TaskSuggestion] { TaskSuggestion.shown(suggestions, reminders: reminders.map(\.title)) }

    /// What is still to do today: the open reminders under Today (late ones that do not repeat are moved there on every sync). The Tasks tab's badge.
    var remainingToday: Int { sections.first { $0.kind == .today }?.reminders.filter { !$0.isCompleted }.count ?? 0 }

    private var reminders: [Reminder] = []
    /// The form to save for a reminder once the change under way is done (`save(_:)`).
    private var queuedForms: [String: ReminderForm] = [:]
    /// The order the person has dragged a section's reminders into, by section id. Kept for the session, as in the Obsidian
    /// plugin: Reminders has no order of its own to keep it in.
    private var manualOrder: [String: [String]] = [:]
    private var started = false
    private var needsRefresh = false
    private let refreshDebounce = Debouncer()
    private var temporaryCount = 0

    init(backend: ReminderBackend) {
        self.backend = backend
        access = backend.access
    }

    // MARK: Syncing

    /// Starts keeping up with Reminders (asking for access the first time) and brings the view up to date.
    func start() async {
        if !started {
            started = true
            backend.onChange = { [weak self] in self?.scheduleRefresh() }
            watchSystem()
        }
        if access == .notDetermined { access = await backend.requestAccess() }
        await refresh()
    }

    /// Starts only if the person has already allowed Reminders, so that what is shown outside the Tasks view (its badge) is kept up to date without asking.
    func startIfAllowed() async {
        if access == .granted { await start() }
    }

    func requestAccess() async {
        access = await backend.requestAccess()
        await refresh()
    }

    func refresh() async {
        access = backend.access
        guard access == .granted else { reminders = []; rebuild(); return }
        guard !isSyncing, savingIDs.isEmpty else { needsRefresh = true; return }   // whoever is busy asks again when done
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            needsRefresh = false
            updateToday()
            do {
                lists = backend.lists()
                defaultList = backend.defaultList()
                let fetched = try await backend.fetch()
                guard savingIDs.isEmpty else { needsRefresh = true; continue }   // a change started meanwhile: what was fetched is already stale
                reminders = fetched
                rebuild()
                message = nil
                await movePastDueToToday()
            } catch {
                message = "Couldn’t read your reminders: \(error.localizedDescription)"
            }
        } while needsRefresh && access == .granted
    }

    private func scheduleRefresh() {
        refreshDebounce.schedule(after: .milliseconds(250)) { [self] in await refresh() }   // a change often arrives as several notifications
    }

    /// The day moving on, the app coming forward and the clock or zone changing all bring the view up to date.
    private func watchSystem() {
        let center = NotificationCenter.default
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange, PlatformApp.didBecomeActive] {
            Task { [weak self] in
                for await _ in center.notifications(named: name) { self?.scheduleRefresh() }
            }
        }
    }

    private func updateToday() {
        let now = CalendarDay(Date())
        if now != today { today = now; rebuild() }
    }

    private func rebuild() {
        let laidOut = ReminderSchedule.displayed(ReminderSchedule.sections(for: ReminderSchedule.visible(reminders, today: today), today: today))
        manualOrder = manualOrder.filter { key, _ in laidOut.contains { $0.id == key } }   // a past day's order goes with the day
        sections = laidOut.map { section in
            var section = section
            section.reminders = ReminderSchedule.ordered(section.reminders, by: manualOrder[section.id])
            return section
        }
    }

    private func movePastDueToToday() async {
        for move in ReminderSchedule.pastDueMoves(reminders, today: today) {
            guard begin(move.reminder.id) else { continue }
            defer { end(move.reminder.id) }
            do { replace(try await backend.update(id: move.reminder.id, ReminderEdit(due: move.due))) }
            catch { message = "Couldn’t move “\(move.reminder.title)” to today: \(error.localizedDescription)" }
        }
    }

    // MARK: Changing

    func reminder(_ id: String) -> Reminder? { reminders.first { $0.id == id } }

    func toggle(_ id: String) {
        guard let before = reminder(id), begin(id) else { return }
        replace(modified(before) { $0.isCompleted.toggle() })
        Task {
            defer { end(id) }
            do { replace(try await backend.setCompleted(id: id, !before.isCompleted)) }
            catch { replace(before); message = "Couldn’t update “\(before.title)”: \(error.localizedDescription)" }
        }
    }

    /// Changes a reminder; `true` if the store took it.
    @discardableResult func edit(_ id: String, _ change: ReminderEdit) async -> Bool {
        await shownEdit(id, change).value
    }

    /// Shows a change to a reminder in this turn, and returns the saving of it (`true` if the store took it; put back if not). In this turn, so
    /// that a list that has just let go of a moved row (the phone's) reads the reminder in its new day, and does not put the row back.
    private func shownEdit(_ id: String, _ change: ReminderEdit) -> Task<Bool, Never> {
        guard let before = reminder(id), !change.isEmpty else { return Task { true } }
        guard begin(id) else { return Task { false } }
        replace(applying(change, to: before))
        return Task {
            defer { end(id) }
            do {
                replace(try await backend.update(id: id, change))
                return true
            } catch {
                replace(before)
                message = "Couldn’t save “\(before.title)”: \(error.localizedDescription)"
                return false
            }
        }
    }

    /// Saves what a form changes in its reminder: now, or, if a change to that reminder is under way, once it is done. A form that comes
    /// while one waits replaces it, as it says all that the one before did and more. For a form that is saved as it is edited.
    func save(_ form: ReminderForm) async {
        let id = form.reminder.id
        guard !savingIDs.contains(id) else { queuedForms[id] = form; return }
        var next: ReminderForm? = form
        while let form = next {
            await edit(id, form.change(from: reminder(id) ?? form.reminder))
            next = queuedForms.removeValue(forKey: id)
        }
    }

    func rename(_ id: String, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != reminder(id)?.title else { return }
        _ = shownEdit(id, ReminderEdit(title: title))
    }

    /// Moves a reminder to a day, keeping its time.
    func move(_ id: String, to day: CalendarDay) {
        guard let r = reminder(id), r.day != day else { return }
        _ = shownEdit(id, ReminderEdit(due: ReminderDue(day: day, time: r.due.time)))
    }

    /// Drops a reminder in a section, before another of its reminders (`before`), or at the end. From another day it also moves
    /// to that day. A suggestion dropped (`TaskSuggestion.dragID`) is added to the section's day.
    func drop(_ id: String, in sectionID: String, before targetID: String? = nil) {
        if let suggestion = shownSuggestions.first(where: { $0.dragID == id }) {
            if let section = sections.first(where: { $0.id == sectionID }) { add(suggestion, to: section) }
            return
        }
        guard id != targetID, let moving = reminder(id), let section = sections.first(where: { $0.id == sectionID }) else { return }
        let isIn = section.reminders.contains { $0.id == id }
        guard isIn || section.acceptsDrops else { return }
        var ids = section.reminders.map(\.id).filter { $0 != id }
        ids.insert(id, at: targetID.flatMap(ids.firstIndex(of:)) ?? ids.endIndex)
        manualOrder[sectionID] = ids
        if !isIn, let day = section.defaultDay, moving.day != day { move(id, to: day) } else { rebuild() }
    }

    // MARK: Suggestions

    /// Adds a suggestion to a day, as a reminder with its title and notes, and it is no longer suggested.
    func add(_ suggestion: TaskSuggestion, on day: CalendarDay) {
        create(NewReminder(title: suggestion.title, notes: suggestion.notes, due: ReminderDue(day: day, time: nil)))
        suggestionUsed(suggestion.id)
    }

    /// The days a suggestion can be added to by name (a menu's Add to): those that take a drop.
    var suggestionDays: [ReminderSection] { sections.filter(\.acceptsDrops) }

    /// Adds a suggestion to a section's day; nothing for one that takes no drop (Past Due, Later).
    func add(_ suggestion: TaskSuggestion, to section: ReminderSection) {
        guard section.acceptsDrops, let day = section.defaultDay else { return }
        add(suggestion, on: day)
    }

    /// Dismisses a suggestion: it is not suggested again.
    func dismiss(_ suggestion: TaskSuggestion) { suggestionUsed(suggestion.id) }

    func delete(_ id: String) {
        guard let before = reminder(id), begin(id) else { return }
        remove(id)
        Task {
            defer { end(id) }
            do { try await backend.delete(id: id) }
            catch { replace(before); message = "Couldn’t delete “\(before.title)”: \(error.localizedDescription)" }
        }
    }

    // MARK: New reminders

    /// Opens a place to type a new reminder: at the end of a section, or under one of its reminders. One that was being typed is
    /// kept first, as leaving it is.
    func beginDraft(in section: ReminderSection, after id: String? = nil) {
        finishDraft()
        let day = id.flatMap(reminder)?.day ?? section.defaultDay ?? today
        draft = Draft(sectionID: section.id, afterID: id, day: max(day, today))
    }

    func cancelDraft() { draft = nil }

    /// Keeps what is being typed (an empty line is dropped): when the person leaves it for something else.
    func finishDraft() {
        if let open = draft { commitDraft(open.id) }
    }

    func draftTitle(_ id: Draft.ID) -> String { draft?.id == id ? draft?.title ?? "" : "" }

    func setDraftTitle(_ title: String, of id: Draft.ID) {
        if draft?.id == id { draft?.title = title }
    }

    /// Creates the reminder being typed; nothing if it has no title. A line that lets go late, after its draft was kept or
    /// another was opened, finds it gone and does nothing.
    func commitDraft(_ id: Draft.ID) {
        guard let current = draft, current.id == id else { return }
        draft = nil
        let title = current.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        create(NewReminder(title: title, due: ReminderDue(day: current.day, time: nil)))
    }

    /// Shows a new reminder at once, under a temporary id, and swaps in the stored one when the store has made it.
    func create(_ new: NewReminder) {
        temporaryCount += 1
        let temporary = "new-\(temporaryCount)"
        let list = new.listID.flatMap { id in lists.first { $0.id == id } } ?? defaultList
        _ = begin(temporary)
        replace(Reminder(id: temporary, title: new.title, notes: new.notes, list: list, due: new.due, isCompleted: false, priority: 0, repeatRule: new.repeatRule))
        Task {
            defer { end(temporary) }
            do {
                let created = try await backend.create(new)
                remove(temporary)
                replace(created)
            } catch {
                remove(temporary)
                message = "Couldn’t add “\(new.title)”: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Local copy

    private func begin(_ id: String) -> Bool { savingIDs.insert(id).inserted }

    private func end(_ id: String) {
        savingIDs.remove(id)
        if savingIDs.isEmpty && needsRefresh { scheduleRefresh() }
    }

    private func replace(_ r: Reminder) {
        if let index = reminders.firstIndex(where: { $0.id == r.id }) { reminders[index] = r } else { reminders.append(r) }
        rebuild()
    }

    private func remove(_ id: String) {
        reminders.removeAll { $0.id == id }
        rebuild()
    }

    private func modified(_ r: Reminder, _ change: (inout Reminder) -> Void) -> Reminder {
        var copy = r
        change(&copy)
        return copy
    }

    private func applying(_ change: ReminderEdit, to r: Reminder) -> Reminder {
        modified(r) {
            if let title = change.title { $0.title = title }
            if let notes = change.notes { $0.notes = notes }
            if let due = change.due { $0.due = due }
            if let id = change.listID { $0.list = lists.first { $0.id == id } ?? $0.list }
            if change.changesRepeat { $0.repeatRule = change.repeatRule }
        }
    }
}

extension TasksModel {
    /// The model the app runs on: Apple Reminders (a debug build started with `-devReminders` uses in-memory ones instead).
    static func makeDefault() -> TasksModel {
        #if DEBUG
        if CommandLine.arguments.contains("-devReminders") { return TasksModel(backend: FakeReminders()) }
        #endif
        return TasksModel(backend: EventKitReminders())
    }
}
