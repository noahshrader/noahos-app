import SwiftUI

/// The folders in a folder of a tab of one folder's own, as rows above its notes (`FolderTab`): each opens its notes (the stack of screens takes the
/// folder's path), and has the menu the folders have (`FolderMenuItems`), held down, and a Delete swipe: what is added, renamed, moved or
/// deleted is decided by the inbox's rules (`InboxSettings`), as there.
struct SubfolderRows: View {
    @Environment(PhoneVault.self) private var vault
    let folders: [FolderNode]
    /// Asked of the list's alerts: the folder a new folder is to be named in, the folder to rename, the folder to delete.
    @Binding var newFolderParent: String?
    @Binding var folderToRename: String?
    @Binding var folderToDelete: String?

    var body: some View {
        Section {
            ForEach(folders) { folder in
                NavigationLink(value: folder.id) {
                    Label(folder.name, systemImage: "folder").badge(folder.count)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !inbox.protects(folder.id) {
                        Button("Delete", systemImage: "trash", role: .destructive) { folderToDelete = folder.id }
                    }
                }
                .contextMenu {
                    FolderMenuItems(folder: folder, tree: vault.folderTree, inbox: inbox,
                                    newNote: { vault.newNote(inFolder: folder.id) }, newFolder: { newFolderParent = folder.id },
                                    rename: { folderToRename = folder.id }, move: { vault.moveFolder(folder.id, into: $0) },
                                    sortFolders: { vault.sortFolders(in: folder.id, names: $0, ascending: $1) }, requestDelete: { folderToDelete = folder.id })
                }
            }
        }
    }

    private var inbox: InboxSettings { vault.state.inbox }
}
