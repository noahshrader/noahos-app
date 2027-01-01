import SwiftUI

/// The folders in a folder, as a "Folders" section under its notes, last in the list: a heading that rolls up (`isCollapsed` and `toggle`, which the list answers for its folder),
/// and a row for each folder, which opens its notes (`open`), has the menu the folders have (`FolderMenuItems`) held down, and a Delete swipe. What is
/// added, renamed, moved or deleted is decided by the inbox's rules (`InboxSettings`), as in the sidebar.
struct ChildFolderSection: View {
    @Environment(PhoneWorkspace.self) private var workspace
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
                            Label { Text(folder.name) } icon: { Image(systemName: "folder").foregroundStyle(.primary) }      // as the name is, not the accent
                            Spacer(minLength: 8)
                            Text(folder.count.formatted()).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .paperRow()
                    .ruledRow(endsSection: folder.id == childFolders.last?.id)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !inbox.protects(folder.id) {
                            DeleteButton { folderToDelete = folder.id }
                        }
                    }
                    .contextMenu {
                        FolderMenuItems(folder: folder, tree: workspace.folderTree, inbox: inbox,
                                        newNote: { workspace.newNote(inFolder: folder.id) }, newFolder: { newFolderParent = folder.id },
                                        rename: { folderToRename = folder.id }, move: { workspace.moveFolder(folder.id, into: $0) },
                                        sortFolders: { workspace.sortFolders(in: folder.id, names: $0, ascending: $1) }, requestDelete: { folderToDelete = folder.id })
                    }
                }
            }
        } header: {
            FoldableHeader(name: ChildFolders.heading, isCollapsed: isCollapsed, tap: toggle, fold: toggle) {
                Text(ChildFolders.heading).sidebarHeadingFont().foregroundStyle(Color.primary)
            }
        }
    }

    private var inbox: InboxSettings { workspace.state.inbox }
}
