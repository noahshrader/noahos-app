import Foundation

/// Which headings of a phone list the person has rolled up (the Tasks view's days, a folder's note groups, the sections of Goals and of the Feed), kept on the device they did it on
/// (the phone writes nothing to the vault for it, and the Mac's views do not roll up). Each list keeps its own (`Store`).
///
/// In Tasks, Today, Tomorrow, Past Due and Later keep their state from day to day; a weekday or a month is named by its date, and is
/// forgotten once it is gone from the view. A folder's groups are named by the folder and the group's name and are kept: the view shows
/// one place at a time, so the rest of what is kept is not its to forget.
nonisolated struct CollapsedSections: Equatable, Sendable {
    /// The lists that keep headings, and the defaults key each keeps them under.
    enum Store: String, Sendable {
        case tasks = "collapsedTaskSections"
        case notes = "collapsedNoteGroups"
        case goals = "collapsedGoalSections"
        case feed = "collapsedFeedSections"
    }

    let store: Store
    private(set) var keys: Set<String>

    init(_ store: Store = .tasks, keys: Set<String> = []) {
        self.store = store
        self.keys = keys
    }

    // MARK: By key

    func isCollapsed(key: String) -> Bool { keys.contains(key) }

    /// Rolls the heading up, or opens it.
    mutating func toggle(key: String) {
        if keys.remove(key) == nil { keys.insert(key) }
    }

    // MARK: Tasks

    /// What a Tasks heading is remembered by.
    static func key(for section: ReminderSection) -> String {
        switch section.kind {
        case .pastDue, .today, .tomorrow, .later: section.kind.rawValue
        case .day, .month: section.id
        }
    }

    func isCollapsed(_ section: ReminderSection) -> Bool { isCollapsed(key: Self.key(for: section)) }

    /// Rolls the heading up, or opens it. `sections` are the headings now in the view: those that are gone are forgotten.
    mutating func toggle(_ section: ReminderSection, among sections: [ReminderSection]) {
        toggle(key: Self.key(for: section))
        keys.formIntersection(sections.map(Self.key(for:)))
    }

    mutating func expand(_ section: ReminderSection) { keys.remove(Self.key(for: section)) }

    // MARK: Notes

    /// What a heading of a folder's (or tag's) note list is remembered by: where the list is, and the heading's name.
    static func key(place: SidebarItem?, heading: String) -> String {
        let name: String
        switch place {
        case .allNotes, nil: name = "all"
        case .folder(let path): name = "folder:" + path
        case .tag(let tag): name = "tag:" + tag
        }
        return name + "\n" + heading
    }

    // MARK: Goals and the Feed

    /// What a section of Goals (`page` is "Goals") or of a Feed topic's summary (`page` is the topic) is remembered by.
    static func key(page: String, heading: String) -> String { page + "\n" + heading }

    // MARK: Kept

    static func load(_ store: Store = .tasks, from defaults: UserDefaults = .standard) -> CollapsedSections {
        CollapsedSections(store, keys: Set(defaults.stringArray(forKey: store.rawValue) ?? []))
    }

    func save(to defaults: UserDefaults = .standard) { defaults.set(keys.sorted(), forKey: store.rawValue) }
}
