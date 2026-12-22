import SwiftUI

/// What a folder's menu offers, one definition for the Mac's sidebar and the phone's folder rows (the phone's sidebar, a UIKit list, has its own
/// menu with the same items, `SidebarList`): a new note or folder in it, its name changed, it moved, its folders put in name order, and it deleted.
/// What may be done with the inbox's folder is decided by `InboxSettings`: nothing is added in it, and it is not renamed, moved or deleted.
struct FolderMenuItems: View {
    let folder: FolderNode
    /// The vault's folders, for where it can be moved to, and the inbox's rules.
    let tree: [FolderNode]
    let inbox: InboxSettings
    /// What "Rename" is called: with the dots where it asks for the name in a sheet, without where the name is edited in place.
    var renameTitle = "Rename…"
    /// What "New Folder" is called, likewise.
    var newFolderTitle = "New Folder…"
    let newNote: () -> Void
    let newFolder: () -> Void
    let rename: () -> Void
    let move: (_ parent: String) -> Void
    let sortFolders: (_ names: [String], _ ascending: Bool) -> Void
    let requestDelete: () -> Void

    var body: some View {
        if inbox.allowsAdding(to: folder.id) {
            Button("New Note", systemImage: "square.and.pencil", action: newNote)
            Button(newFolderTitle, systemImage: "folder.badge.plus", action: newFolder)
        }
        if !inbox.protects(folder.id) {
            Button(renameTitle, systemImage: "pencil", action: rename)
            MoveMenu(destinations: tree.destinations(forMoving: folder.id, inbox: inbox), move: move)
        }
        if let names = folder.children?.map(\.name), !names.isEmpty {      // only a folder that has folders in it has an order to change
            Menu("Sort Folders", systemImage: "arrow.up.arrow.down") {
                Button("Name (A to Z)") { sortFolders(names, true) }
                Button("Name (Z to A)") { sortFolders(names, false) }
            }
        }
        if !inbox.protects(folder.id) {
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: requestDelete)
        }
    }
}
