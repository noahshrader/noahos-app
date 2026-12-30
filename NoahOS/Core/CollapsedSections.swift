import Foundation

/// Which headings of a list the person has rolled up (the Tasks view's days, a folder's note groups and its Folders heading, the sections of the Feed), kept on the
/// device they did it on (nothing is written to the workspace for it). Each list keeps its own (`Store`).
///
/// In Tasks, Today, Tomorrow, Past Due and Later keep their state from day to day; a weekday or a month is named by its date, and is
/// forgotten once it is gone from the view. A folder's groups are named by the folder and the group's name and are kept: the view shows
/// one place at a time, so the rest of what is kept is not its to forget. The Mac keeps a folder's Folders heading in `notes`.
nonisolated struct CollapsedSections: Equatable, Sendable {
    /// The lists that keep headings, and the defaults key each keeps them under.
    enum Store: String, Sendable {
        case tasks = "collapsedTaskSections"
        case notes = "collapsedNoteGroups"
        case feed = "collapsedFeedSections"
        case hiddenFolders = "hiddenChildFolders"      // not rolled up but hidden: a folder's Folders (`ChildFolders`)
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

    // MARK: Notes and the Feed

    /// What a heading is remembered by: the page it is on (a folder's note list, a Feed topic) and its name.
    static func key(page: String, heading: String) -> String { page + "\n" + heading }

    /// What a heading of a folder's (or tag's) note list is remembered by: where the list is, and the heading's name.
    static func key(place: SidebarItem?, heading: String) -> String {
        let name: String
        switch place {
        case .allNotes, nil: name = "all"
        case .folder(let path): name = "folder:" + path
        case .tag(let tag): name = "tag:" + tag
        }
        return key(page: name, heading: heading)
    }

    // MARK: Kept

    static func load(_ store: Store = .tasks, from defaults: UserDefaults = .standard) -> CollapsedSections {
        CollapsedSections(store, keys: Set(defaults.stringArray(forKey: store.rawValue) ?? []))
    }

    func save(to defaults: UserDefaults = .standard) { defaults.set(keys.sorted(), forKey: store.rawValue) }
}
