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

    /// The inbox's symbol, in the sidebar and the lists of folders.
    static let symbol = "tray"
}

/// A folder kept at the top of the list of folders, above all the others, as a row of that list: the inbox's (with its own symbol) and the planner's. It does not open
/// out (the folders in it are in its note list), it is not dragged anywhere, and nothing is dropped above it.
nonisolated struct PinnedFolder: Equatable, Sendable {
    let folder: FolderNode
    let symbol: String
}

nonisolated extension FolderNode {
    /// The folder as a row that does not open out.
    var withoutChildren: FolderNode { FolderNode(id: id, name: name, children: nil, count: count, ownCount: ownCount) }
}

nonisolated extension Array where Element == FolderNode {
    /// The folder at `path`, with the folders in it, taken out of the tree (nil if there is none), and the other folders as they were: a
    /// folder left with no folders in it is a leaf. For the folders the sidebar shows apart from the rest (the inbox's, the planner's).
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

    /// The inbox folder as a node, with its folders in it, and the other folders as they were. A folder shows in the vault only once it holds
    /// a note, so an inbox that has none is an empty node. Nil when the inbox is the vault's top.
    func separatingInbox(_ settings: InboxSettings) -> (inbox: FolderNode?, others: [FolderNode]) {
        guard settings.place != nil else { return (nil, self) }
        let (found, others) = separatingFolder(settings.folder)
        return (found ?? FolderNode(id: settings.folder, name: settings.name, children: nil, count: 0), others)
    }
}

nonisolated extension VaultState {
    /// The vault's folders as the sidebars (the Mac's and the phone's) show them: the inbox's folder, with the folders in it (there before it
    /// has a note, `separatingInbox`), and the planner's, with the years in it (once it is in the vault, `plannerFolder`), each apart, and all the
    /// others together.
    struct SidebarSections {
        let inbox: FolderNode?
        let planner: FolderNode?
        let others: [FolderNode]

        /// The inbox's folder and the planner's as rows kept above the others.
        var inboxRow: PinnedFolder? { inbox.map { PinnedFolder(folder: $0.withoutChildren, symbol: InboxSettings.symbol) } }
        var plannerRow: PinnedFolder? { planner.map { PinnedFolder(folder: $0.withoutChildren, symbol: Planner.folderSymbol) } }
        /// The rows kept above the others: the inbox's, then the planner's (the Mac's sidebar; the phone's Notes tab has only the planner's, the inbox being a tab).
        var pinned: [PinnedFolder] { [inboxRow, plannerRow].compactMap { $0 } }
    }

    /// The symbol a place goes by in a title: the inbox's and the planner's own, as their sidebar rows have, else the place's.
    func symbol(of place: SidebarItem) -> String {
        if place == inbox.place { return InboxSettings.symbol }
        return isPlanner(place) ? Planner.folderSymbol : place.symbol
    }

    func sidebarSections(of tree: [FolderNode]) -> SidebarSections {
        let (inbox, rest) = tree.separatingInbox(self.inbox)
        let (planner, others) = rest.separatingFolder(plannerFolder)
        return SidebarSections(inbox: inbox, planner: planner, others: others)
    }
}
