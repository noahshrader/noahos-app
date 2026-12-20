import Foundation

/// The inbox: the folder that what arrives to be sorted later is put in. The person turns it on and chooses the folder in Settings (Inbox); it is
/// kept in the vault's state file, so it follows the folder when that is moved or renamed and is the same on every device. While it is on the app
/// keeps the folder as it is: nothing is added to it, and the folder itself is not renamed, moved or deleted (the notes in it are sorted out as
/// any notes are).
nonisolated struct InboxSettings: Codable, Equatable, Sendable {
    var enabled = true
    var folder = "Inbox"

    init() {}

    /// A key that is missing, or not a folder path, keeps the default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? folder
    }
}

nonisolated extension InboxSettings {
    /// The inbox's place in the sidebar and the notes of it, or nil when it is off, or is the vault's top, which has no folder to show.
    var place: SidebarItem? { enabled && !folder.isEmpty ? .folder(folder) : nil }

    /// `path` is the inbox's folder itself, which is not renamed, moved or deleted.
    func protects(_ path: String) -> Bool { place != nil && path == folder }

    /// Whether a note or folder may be made in `path` or moved into it: not in the inbox's folder, or in one of the folders in it.
    func allowsAdding(to path: String) -> Bool { place == nil || !FolderPath.isWithin(path, folder: folder) }

    /// What the person is told when something is refused.
    static let keptMessage = "The inbox is kept as it is: nothing is added to it, and its folder is not renamed, moved or deleted. Turn the inbox off in Settings to change that."

    /// What the inbox is called: its folder's name.
    var name: String { FolderPath.name(of: folder) }
}

nonisolated extension Array where Element == FolderNode {
    /// The folder at `path`, with the folders in it, taken out of the tree (nil if there is none), and the other folders as they were: a
    /// folder left with no folders in it is a leaf. For the folders the sidebar shows apart from the rest.
    func separatingFolder(_ path: String?) -> (folder: FolderNode?, others: [FolderNode]) {
        guard let path, !path.isEmpty else { return (nil, self) }
        var found: FolderNode?
        func without(_ nodes: [FolderNode]) -> [FolderNode] {
            nodes.compactMap { node in
                if node.id == path { found = node; return nil }
                guard FolderPath.isWithin(path, folder: node.id) else { return node }
                var kept = node
                let kids = without(node.children ?? [])
                kept.children = kids.isEmpty ? nil : kids
                return kept
            }
        }
        let others = without(self)
        return (found, others)
    }

    /// A shortcut to the folder at `path`: its node without the folders in it, so that its row lists its own notes and nothing below them, and the
    /// tree as it was (the folder stays where it is). Nil if there is no such folder. For the year's folder, shown under Home as well as in the planner's.
    func shortcut(to path: String?) -> FolderNode? {
        guard let path, !path.isEmpty, var node = folders(in: FolderPath.parent(of: path)).first(where: { $0.id == path }) else { return nil }
        node.children = nil
        node.count = node.ownCount
        return node
    }

    /// The inbox folder as a node, with its folders in it, and the other folders as they were. A folder shows in the vault only once it holds
    /// a note, so an inbox that has none is an empty node. Nil when the inbox is the vault's top.
    func separatingInbox(_ settings: InboxSettings) -> (inbox: FolderNode?, others: [FolderNode]) {
        guard settings.place != nil else { return (nil, self) }
        let (found, others) = separatingFolder(settings.folder)
        return (found ?? FolderNode(id: settings.folder, name: settings.name, children: nil, count: 0), others)
    }
}
