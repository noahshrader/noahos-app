import SwiftUI

/// The folders in a folder, as a "Folders" section under its notes, last in the list: a heading that rolls up (`isCollapsed` and `toggle`, which the list answers for its folder),
/// and a row for each folder, which opens its notes (`open`), has the menu the folders have (`FolderMenuItems`) held down, and a Delete swipe. What is
/// added, renamed, moved or deleted is decided by the inbox's rules (`InboxSettings`), as in the sidebar.
struct ChildFolderSection: View {
    @Environment(PhoneVault.self) private var vault
    let childFolders: [FolderNode]
    let open: (_ folder: String) -> Void
    /// Whether the heading is rolled up, and rolls it up or opens it.
    let isCollapsed: Bool
    let toggle: () -> Void
    /// Asked of the list's alerts: the folder a new folder is to be named in, the folder to rename, the folder to delete.
    @Binding var newFolderParent: String?
    @Binding var folderToRename: String?
    @Binding var folderToDelete: String?

    var body: some View {
        Section {
            if !isCollapsed {
                ForEach(childFolders) { folder in
                    Button { open(folder.id) } label: {
                        HStack {
                            Label(folder.name, systemImage: "folder")
                            Spacer(minLength: 8)
                            Text(folder.count.formatted()).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .selectionDisabled()      // a folder opens by its button, and is not the list's selection (the open note, which the split view shows)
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
        } header: {
            FoldableHeader(name: ChildFolders.heading, isCollapsed: isCollapsed, tap: toggle, fold: toggle) {
                Text(ChildFolders.heading).font(.sidebarHeading).foregroundStyle(Color.primary)
            }
        }
    }

    private var inbox: InboxSettings { vault.state.inbox }
}
