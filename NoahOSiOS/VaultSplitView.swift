import SwiftUI

/// Folders, then the notes of the folder, then the note: three columns on an iPad, a stack of three screens on an iPhone.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            FolderSidebar(choosesFolder: choosesFolder, open: { column = .content })
        } content: {
            NoteListScreen()
        } detail: {
            if let id = vault.noteSelection, let note = vault.index.notesByID[id] {
                NoteReaderScreen(note: note)
            } else {
                ContentUnavailableView("No note selected", systemImage: "doc.text")
            }
        }
    }
}

/// The vault's folders in the order the vault keeps them, and the tags. (There is no list of every note, as on the Mac.)
private struct FolderSidebar: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void
    /// Shows the notes of what was chosen.
    let open: () -> Void

    var body: some View {
        SidebarList(folders: vault.folderTree, tags: vault.index.tags,
                    open: { vault.sidebarSelection = $0; open() }, refresh: { vault.rescan() })
            .ignoresSafeArea()
            .navigationTitle("NoahOS")
            .task(id: vault.index.notes.count) {
                // a vault with no folders has no sidebar worth showing: go straight to its notes
                if vault.folderTree.isEmpty, vault.sidebarSelection == .allNotes { open() }
            }
            .overlay(alignment: .bottom) {
                if let message = vault.errorMessage { Text(message).foregroundStyle(.red).padding() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Vault", systemImage: "ellipsis.circle") {
                        Button("Choose Another Folder…", systemImage: "folder", action: choosesFolder)
                        Button("Reload", systemImage: "arrow.clockwise") { vault.rescan() }
                    }
                }
            }
    }
}
