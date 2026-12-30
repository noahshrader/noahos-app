import SwiftUI

/// What a folder's menu offers, one definition for the Mac's sidebar and the phone's folder rows (the phone's sidebar, a UIKit list, has its own
/// menu with the same items, `SidebarList`): a new note or folder in it, its name changed, it moved, its folders put in name order, and it deleted.
/// What may be done with the inbox's folder is decided by `InboxSettings`: nothing is added in it, and it is not renamed, moved or deleted.
struct FolderMenuItems: View {
    let folder: FolderNode
    /// The workspace's folders, for where it can be moved to, and the inbox's rules.
    let tree: [FolderNode]
    let inbox: InboxSettings
    /// What "Rename" is called: with the dots where it asks for the name in a sheet, without where the name is edited in place.
    var renameTitle = WorkspaceMenuAction.rename.title
    /// What "New Folder" is called, likewise.
    var newFolderTitle = WorkspaceMenuAction.newFolder.title
    let newNote: () -> Void
    let newFolder: () -> Void
    let rename: () -> Void
    let move: (_ parent: String) -> Void
    let sortFolders: (_ names: [String], _ ascending: Bool) -> Void
    let requestDelete: () -> Void

    var body: some View {
        if inbox.allowsAdding(to: folder.id) {
            Button(.newNote, perform: newNote)
            Button(.newFolder, title: newFolderTitle, perform: newFolder)
        }
        if !inbox.protects(folder.id) {
            Button(.rename, title: renameTitle, perform: rename)
            MoveMenu(destinations: tree.destinations(forMoving: folder.id, inbox: inbox), move: move)
        }
        if let names = folder.children?.map(\.name), !names.isEmpty {      // only a folder that has folders in it has an order to change
            Menu {
                Button(.nameAscending) { sortFolders(names, true) }
                Button(.nameDescending) { sortFolders(names, false) }
            } label: { WorkspaceMenuActionLabel(action: .sortFolders) }
        }
        if !inbox.protects(folder.id) {
            Divider()
            DeleteButton(action: requestDelete)
        }
    }
}
