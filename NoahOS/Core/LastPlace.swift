import Foundation

/// Where a person was in a workspace when they left it: the folder or tag the list showed, the note that was open, and the notes open in windows of their own. Kept on the device,
/// for each workspace (as Apple Notes does), so that the app opens where it was left. Only a record of a choice: whether the place is still
/// there is for the workspace, as it is now, to say (`SidebarItem.isAvailable`).
nonisolated struct LastPlace: Codable, Equatable, Sendable {
    var sidebar: SidebarItem?
    var note: String?
    /// The notes open in windows of their own, by the token the Mac's window is named by (`NoteWindow`), so that the windows come back at the next launch.
    var windows: [UUID: String] = [:]

    static func load(for root: URL, from defaults: UserDefaults = .standard) -> LastPlace? {
        defaults.data(forKey: key(for: root)).flatMap { try? JSONDecoder().decode(LastPlace.self, from: $0) }
    }

    func save(for root: URL, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(for: root)) }
    }

    private static func key(for root: URL) -> String { "lastPlace:" + root.standardizedFileURL.path }
}

extension LastPlace {
    /// Lenient: what was kept before windows were remembered has none.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sidebar = try c.decodeIfPresent(SidebarItem.self, forKey: .sidebar)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        windows = try c.decodeIfPresent([UUID: String].self, forKey: .windows) ?? [:]
    }
}
