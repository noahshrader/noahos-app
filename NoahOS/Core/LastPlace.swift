import Foundation

/// Where a person was in a vault when they left it: the folder or tag the list showed, and the note that was open. Kept on the device,
/// for each vault (as Apple Notes does), so that the app opens where it was left. Only a record of a choice: whether the place is still
/// there is for the vault, as it is now, to say (`SidebarItem.isAvailable`).
nonisolated struct LastPlace: Codable, Equatable, Sendable {
    var sidebar: SidebarItem?
    var note: String?

    static func load(for root: URL, from defaults: UserDefaults = .standard) -> LastPlace? {
        defaults.data(forKey: key(for: root)).flatMap { try? JSONDecoder().decode(LastPlace.self, from: $0) }
    }

    func save(for root: URL, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(for: root)) }
    }

    private static func key(for root: URL) -> String { "lastPlace:" + root.standardizedFileURL.path }
}
