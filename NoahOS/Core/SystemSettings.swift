import Foundation

/// The workspace's settings that the phone offers in the system's Settings app (`Settings.bundle`, its `Root.plist`), which can only keep them as values in the app's `UserDefaults`
/// under the keys of `Key`: so they are the workspace's (`WorkspaceState`) copied there and, when the person changes one there, copied back. A Settings page has no pickers, so a folder or a
/// note is typed as a path, and the birthday as `2026-12-16`; what is typed that is no use is ignored (and the page shows what is kept again).
///
/// What the page shows is a mirror of the workspace's settings, made whenever they change. The person's change is what the page holds that is not what was last mirrored
/// (`applied(to:changedFrom:)`), and only that is taken: a setting another device changed meanwhile, and the person did not touch, is kept as it is.
nonisolated struct SystemSettings: Equatable, Sendable {
    /// The keys of the page's specifiers, as `Root.plist` has them.
    enum Key: String, CaseIterable {
        case theme, accent, linkChips
        case sortField = "defaultSortField", sortDirection = "defaultSortDirection"
        case inboxEnabled, inboxFolder
        case plannerEnabled, template = "plannerTemplate", plannerFolder
        case birthday = "timelineBirthday", endingAge = "timelineEndingAge"
        case careerEnabled, careerLookingFor, careerRegion
    }

    var theme: Theme
    var accent: AccentChoice
    var linkChips: Bool
    var sortField: NoteSortField
    var sortDirection: NoteSortDirection
    var inboxEnabled: Bool
    var inboxFolder: String
    var plannerEnabled: Bool
    /// The day template's path; empty for none.
    var template: String
    var plannerFolder: String
    /// The day, as `2026-12-16`; empty for none.
    var birthday: String
    var endingAge: Int
    var careerEnabled: Bool
    var careerLookingFor: String
    var careerRegion: CareerRegion

    init(_ state: WorkspaceState) {
        theme = state.theme
        accent = state.accent
        linkChips = state.linkChips
        sortField = state.defaultSort.field
        sortDirection = state.defaultSort.direction
        inboxEnabled = state.inbox.enabled
        inboxFolder = state.inbox.folder
        plannerEnabled = state.dailyNote.enabled
        template = state.dailyNote.template ?? ""
        plannerFolder = state.goals.plannerFolder
        birthday = state.timeline.birthDay?.key ?? ""
        endingAge = state.timeline.endingAge
        careerEnabled = state.career.enabled
        careerLookingFor = state.career.lookingFor
        careerRegion = state.career.region
    }

    /// What the page holds, as it holds it: text for what is typed, and the names of the choices.
    var values: [String: Any] {
        [Key.theme.rawValue: theme.rawValue, Key.accent.rawValue: accent.rawValue, Key.linkChips.rawValue: linkChips, Key.sortField.rawValue: sortField.systemValue, Key.sortDirection.rawValue: sortDirection.systemValue,
         Key.inboxEnabled.rawValue: inboxEnabled, Key.inboxFolder.rawValue: inboxFolder,
         Key.plannerEnabled.rawValue: plannerEnabled, Key.template.rawValue: template, Key.plannerFolder.rawValue: plannerFolder,
         Key.birthday.rawValue: birthday, Key.endingAge.rawValue: String(endingAge),
         Key.careerEnabled.rawValue: careerEnabled, Key.careerLookingFor.rawValue: careerLookingFor, Key.careerRegion.rawValue: careerRegion.rawValue]
    }

    /// The settings `values` hold, with `fallback`'s for each that it does not hold, or holds as something no use (a day that is not on the calendar, an age out of range).
    init(values: [String: Any], fallback: SystemSettings) {
        self = fallback
        func value<T>(_ key: Key) -> T? { values[key.rawValue] as? T }
        if let name: String = value(.theme), let theme = Theme(rawValue: name) { self.theme = theme }
        if let name: String = value(.accent), let accent = AccentChoice(rawValue: name) { self.accent = accent }
        if let on: Bool = value(.linkChips) { linkChips = on }
        if let name: String = value(.sortField), let field = NoteSortField(systemValue: name) { sortField = field }
        if let name: String = value(.sortDirection), let direction = NoteSortDirection(systemValue: name) { sortDirection = direction }
        if let on: Bool = value(.inboxEnabled) { inboxEnabled = on }
        if let path: String = value(.inboxFolder) { inboxFolder = FolderPath.cleaned(path) }
        if let on: Bool = value(.plannerEnabled) { plannerEnabled = on }
        if let path: String = value(.template) { template = path.trimmingCharacters(in: .whitespaces) }
        if let path: String = value(.plannerFolder) { plannerFolder = FolderPath.cleaned(path) }
        if let text: String = value(.birthday) {
            let typed = text.trimmingCharacters(in: .whitespaces)
            if typed.isEmpty { birthday = "" } else if let day = CalendarDay(key: typed) { birthday = day.key }
        }
        if let text: String = value(.endingAge), let age = Int(text.trimmingCharacters(in: .whitespaces)), TimelineSettings.endingAges.contains(age) { endingAge = age }
        if let on: Bool = value(.careerEnabled) { careerEnabled = on }
        if let text: String = value(.careerLookingFor), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { careerLookingFor = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let name: String = value(.careerRegion), let region = CareerRegion(rawValue: name) { careerRegion = region }
    }

    /// `state` with what the person changed on the page (what this holds that `base`, what was last mirrored, did not) made in it; nothing else of it is touched.
    func applied(to state: WorkspaceState, changedFrom base: SystemSettings) -> WorkspaceState {
        let current = SystemSettings(state)
        var state = state
        func take<T: Equatable>(_ key: KeyPath<SystemSettings, T>, _ make: (inout WorkspaceState, T) -> Void) {
            let mine = self[keyPath: key]
            if mine != base[keyPath: key], mine != current[keyPath: key] { make(&state, mine) }
        }
        take(\.theme) { $0.theme = $1 }
        take(\.accent) { $0.accent = $1 }
        take(\.linkChips) { $0.linkChips = $1 }
        take(\.sortField) { $0.defaultSort = NoteSort($1, $0.defaultSort.direction) }
        take(\.sortDirection) { $0.defaultSort = NoteSort($0.defaultSort.field, $1) }
        take(\.inboxEnabled) { $0.inbox.enabled = $1 }
        take(\.inboxFolder) { $0.inbox.folder = $1 }
        take(\.plannerEnabled) { $0.dailyNote.enabled = $1 }
        take(\.template) { $0.dailyNote.template = $1.isEmpty ? nil : $1 }
        take(\.plannerFolder) { $0.goals.plannerFolder = $1 }
        take(\.birthday) { $0.timeline.birthday = $1.isEmpty ? nil : $1 }
        take(\.endingAge) { $0.timeline.endingAge = $1 }
        take(\.careerEnabled) { $0.career.enabled = $1 }
        take(\.careerLookingFor) { $0.career.lookingFor = $1 }
        take(\.careerRegion) { $0.career.region = $1 }
        return state
    }
}

extension SystemSettings {
    /// Where the page's values were last mirrored from the workspace's settings, as the page's values were then: what the person's change is told from.
    private static let mirrorKey = "systemSettingsMirror"

    /// The change to the workspace's settings that the person has made on the page since they were last mirrored (`mirror`), or nil if they have made none. `state` is the
    /// settings as they are now, which another device may have changed meanwhile: only what the person changed is taken, over that.
    static func pageChange(in defaults: UserDefaults, comparedTo state: WorkspaceState) -> ((inout WorkspaceState) -> Void)? {
        guard let saved = defaults.dictionary(forKey: mirrorKey) else { return nil }
        let mirrored = SystemSettings(values: saved, fallback: SystemSettings(state))
        let page = SystemSettings(values: Dictionary(uniqueKeysWithValues: Key.allCases.compactMap { key in defaults.object(forKey: key.rawValue).map { (key.rawValue, $0) } }),
                                  fallback: mirrored)
        guard page != mirrored else { return nil }
        return { $0 = page.applied(to: $0, changedFrom: mirrored) }
    }

    /// Puts the workspace's settings on the page: what it shows is what they are (and a change of the person's that was no use is put back), and what it holds is what the next
    /// change of the person's is told from.
    static func mirror(_ state: WorkspaceState, to defaults: UserDefaults) {
        let values = SystemSettings(state).values
        for (key, value) in values { defaults.set(value, forKey: key) }
        defaults.set(values, forKey: mirrorKey)
    }
}

/// What the page's choices are called, in `Root.plist` too (a test keeps the two together).
extension NoteSortField {
    var systemValue: String {
        switch self {
        case .modified: "modified"
        case .created: "created"
        case .title: "title"
        }
    }

    init?(systemValue: String) {
        guard let field = Self.allCases.first(where: { $0.systemValue == systemValue }) else { return nil }
        self = field
    }
}

extension NoteSortDirection {
    var systemValue: String { self == .ascending ? "ascending" : "descending" }

    init?(systemValue: String) {
        guard let direction = Self.allCases.first(where: { $0.systemValue == systemValue }) else { return nil }
        self = direction
    }
}
