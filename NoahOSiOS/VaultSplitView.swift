import SwiftUI

/// Folders, then the notes of the folder, then the note: three columns on an iPad, a stack of three screens on an iPhone.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        @Bindable var vault = vault
        NavigationSplitView(preferredCompactColumn: $column) {
            FolderSidebar(choosesFolder: choosesFolder, open: { column = .content })
        } content: {
            NoteListScreen(place: vault.sidebarSelection, groups: vault.noteGroups, selection: $vault.noteSelection)
        } detail: {
            NoteDetail(id: vault.noteSelection)
        }
        .onAppear { if vault.noteSelection != nil { column = .detail } }      // a note chosen before the tab was first shown (a search)
        .onChange(of: vault.noteSelection) { _, id in if id != nil { column = .detail } }   // a note opened from elsewhere (a link in the Feed)
    }
}

/// The note open in a tab's reader, or a prompt to choose one.
struct NoteDetail: View {
    @Environment(PhoneVault.self) private var vault
    let id: String?

    var body: some View {
        if let id, let note = vault.index.notesByID[id] {
            NoteEditorScreen(note: note).id(note.id)      // a note of its own for each note: its text, its undo, its session
        } else {
            ContentUnavailableView("No note selected", systemImage: "doc.text")
        }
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
    /// The folder the person has asked to delete, and has not yet answered the question about.
    @State private var folderToDelete: String?

    var body: some View {
        GeometryReader { proxy in
            SidebarList(folders: vault.sidebarFolders, tags: vault.index.tags, open: { vault.sidebarSelection = $0; open() },
                        refresh: { vault.rescan() }, bottomInset: proxy.safeAreaInsets.bottom,
                        expanded: vault.savedSidebarExpansion, expansionChanged: vault.saveSidebarExpansion,
                        folderActions: FolderActions(newNote: { vault.newNote(inFolder: $0) }, newFolder: { newFolderParent = $0 }, rename: { folderToRename = $0 }, move: vault.moveFolder,
                                                     sortFolders: vault.sortFolders, requestDelete: { folderToDelete = $0 }))
                .newFolderAlert(in: $newFolderParent)
                .renameFolderAlert(of: $folderToRename)
                .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { vault.deleteFolder($0) }
                .ignoresSafeArea()   // the list runs under the navigation bar (which is how its large title follows it) and the tab bar below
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
            SearchToolbarItem()
        }
    }
}
