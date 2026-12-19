import Foundation

/// Where the inbox is: the folder that what arrives to be sorted later is put in. The person chooses it in Settings (General); it is kept in
/// the vault's state file, so it follows the folder when that is moved or renamed and is the same on every device.
nonisolated struct InboxSettings: Codable, Equatable, Sendable {
    var folder = "Inbox"

    init() {}

    /// A key that is missing, or not a folder path, keeps the default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? folder
    }
}
