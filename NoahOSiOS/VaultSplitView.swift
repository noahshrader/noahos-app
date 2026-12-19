import SwiftUI

/// Folders, then the notes of the folder, then the note: three columns on an iPad, a stack of three screens on an iPhone.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    let choosesFolder: () -> Void
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            FolderSidebar(choosesFolder: choosesFolder, open: { column = .content })
                .phoneTabBar()
        } content: {
            NoteListScreen()
                .phoneTabBar()
        } detail: {
            if let id = vault.noteSelection, let note = vault.index.notesByID[id] {
                NoteEditorScreen(note: note).id(note.id)   // a note of its own for each note: its text, its undo, its session
            } else {
                ContentUnavailableView("No note selected", systemImage: "doc.text")
            }
        }
        .onChange(of: vault.noteSelection) { _, id in if id != nil { column = .detail } }   // a note opened from elsewhere (a link in the Feed)
        .onChange(of: navigation.foldersRequests) { column = .sidebar }   // the Notes icon, tapped while the notes show
    }
}

/// The vault's folders in the order the vault keeps them, and the tags. (There is no list of every note, as on the Mac.)
private struct FolderSidebar: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void
    /// Shows the notes of what was chosen.
    let open: () -> Void
    /// The folder a new folder is being named in.
    @State private var newFolderParent: String?
    /// The folder being renamed.
    @State private var folderToRename: String?

    var body: some View {
        GeometryReader { proxy in
            SidebarList(folders: vault.folderTree, tags: vault.index.tags, open: { vault.sidebarSelection = $0; open() },
                        refresh: { vault.rescan() }, bottomInset: proxy.safeAreaInsets.bottom,
                        expanded: vault.savedSidebarExpansion, expansionChanged: vault.saveSidebarExpansion,
                        folderActions: FolderActions(newNote: { vault.newNote(inFolder: $0) }, newFolder: { newFolderParent = $0 }, rename: { folderToRename = $0 }, move: vault.moveFolder,
                                                     sortFolders: vault.sortFolders))
                .newFolderAlert(in: $newFolderParent)
                .renameFolderAlert(of: $folderToRename)
                .ignoresSafeArea()   // the list runs under the navigation bar (which is how its large title follows it) and the bar below
        }
        .navigationTitle("Notes")
        .task(id: vault.index.notes.count) {
            // a vault with no folders has no sidebar worth showing: go straight to its notes
            if vault.folderTree.isEmpty, vault.sidebarSelection == .allNotes { open() }
        }
        .overlay(alignment: .bottom) {
            if let message = vault.errorMessage { Text(message).foregroundStyle(.red).padding() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Vault", systemImage: "ellipsis") {
                    Button("Choose Another Folder…", systemImage: "folder", action: choosesFolder)
                    Button("Reload", systemImage: "arrow.clockwise") { vault.rescan() }
                }
            }
        }
    }
}
