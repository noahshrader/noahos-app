import Foundation

/// Which headings of the Tasks view the person has rolled up, kept on the device they did it on (the phone writes nothing to the vault
/// for it, and the Mac's view does not roll up). Today, Tomorrow, Past Due and Later keep their state from day to day; a weekday or a
/// month is named by its date, and is forgotten once it is gone from the view.
nonisolated struct CollapsedSections: Equatable, Sendable {
    private(set) var keys: Set<String>

    private static let defaultsKey = "collapsedTaskSections"

    init(keys: Set<String> = []) { self.keys = keys }

    /// What the heading is remembered by.
    static func key(for section: ReminderSection) -> String {
        switch section.kind {
        case .pastDue, .today, .tomorrow, .later: section.kind.rawValue
        case .day, .month: section.id
        }
    }

    func isCollapsed(_ section: ReminderSection) -> Bool { keys.contains(Self.key(for: section)) }

    /// Rolls the heading up, or opens it. `sections` are the headings now in the view: those that are gone are forgotten.
    mutating func toggle(_ section: ReminderSection, among sections: [ReminderSection]) {
        let key = Self.key(for: section)
        if keys.remove(key) == nil { keys.insert(key) }
        keys.formIntersection(sections.map(Self.key(for:)))
    }

    mutating func expand(_ section: ReminderSection) { keys.remove(Self.key(for: section)) }

    static func load(from defaults: UserDefaults = .standard) -> CollapsedSections {
        CollapsedSections(keys: Set(defaults.stringArray(forKey: defaultsKey) ?? []))
    }

    func save(to defaults: UserDefaults = .standard) { defaults.set(keys.sorted(), forKey: Self.defaultsKey) }
}
