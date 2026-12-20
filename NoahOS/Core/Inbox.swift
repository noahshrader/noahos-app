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

nonisolated extension InboxSettings {
    /// The inbox's place in the sidebar and the notes of it, or nil when the inbox is the vault's top, which has no folder to show.
    var place: SidebarItem? { folder.isEmpty ? nil : .folder(folder) }

    /// What the inbox is called: its folder's name.
    var name: String { FolderPath.name(of: folder) }
}

nonisolated extension Array where Element == FolderNode {
    /// The inbox folder as a node, with its folders in it, and the other folders as they were. A folder shows in the vault only once it holds
    /// a note, so an inbox that has none is an empty node. Nil when the inbox is the vault's top.
    func separatingInbox(_ settings: InboxSettings) -> (inbox: FolderNode?, others: [FolderNode]) {
        guard !settings.folder.isEmpty else { return (nil, self) }
        var found: FolderNode?
        func without(_ nodes: [FolderNode]) -> [FolderNode] {
            nodes.compactMap { node in
                if node.id == settings.folder { found = node; return nil }
                guard FolderPath.isWithin(settings.folder, folder: node.id) else { return node }
                var kept = node
                let kids = without(node.children ?? [])
                kept.children = kids.isEmpty ? nil : kids
                return kept
            }
        }
        let others = without(self)
        return (found ?? FolderNode(id: settings.folder, name: settings.name, children: nil, count: 0), others)
    }
}
