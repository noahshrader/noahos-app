import SwiftUI

/// Folders, then the notes of the folder, then the note: three columns on an iPad, a stack of three screens on an iPhone.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    let choosesFolder: () -> Void
    @State private var column = NavigationSplitViewColumn.sidebar
    @State private var showedWhereItWas = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            FolderSidebar(choosesFolder: choosesFolder, open: { column = .content })
                .phoneTabBar(search: .opensList)
        } content: {
            NoteListScreen()
                .phoneTabBar(search: .field)
        } detail: {
            if let id = vault.noteSelection, let note = vault.index.notesByID[id] {
                NoteEditorScreen(note: note).id(note.id)   // a note of its own for each note: its text, its undo, its session
            } else {
                ContentUnavailableView("No note selected", systemImage: "doc.text")
            }
        }
        .onAppear { showWhereItWas() }
        .onChange(of: vault.noteSelection) { _, id in if id != nil { column = .detail } }   // a note opened from elsewhere (a link in the Feed)
        .onChange(of: navigation.foldersRequests) { column = .sidebar; vault.endSearch() }   // the Notes icon, tapped while the notes show
        .onChange(of: column) { if column == .sidebar { vault.endSearch() } }   // back to the folders, from the search page or from a note
        .onChange(of: navigation.place) { if navigation.place != .notes { vault.endSearch() } }   // another screen: the search is left
        .onChange(of: navigation.searchRequests) {   // the folders' search field
            vault.isSearchActive = true
            if !isCompact { column = .content; navigation.requestSearchFocus() }      // beside the folders, the notes list is the one to type in
        }
        .overlay {
            if showsSearchPage {
                NavigationStack { NoteListScreen().phoneTabBar(search: .page) }
                    .background(Color(.systemBackground))
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
        }
        .animation(.default, value: showsSearchPage)
    }
}

extension VaultSplitView {
    private var isCompact: Bool { sizeClass == .compact }

    /// Search started on the folders of an iPhone: its page comes in over them, fading, and not as a screen pushed from the side, since it
    /// is not a place within the folders but a page of its own. (Started on the notes list, or beside the folders of an iPad, it is that list.)
    private var showsSearchPage: Bool { isCompact && vault.isSearchActive && column == .sidebar }

    /// The first time the vault is shown: the screen the person left it on, as Apple Notes opens (the note, or the folder's notes). Only then,
    /// since a selection already made does not move the screens by itself, and later the person may have gone back on purpose.
    private func showWhereItWas() {
        guard !showedWhereItWas else { return }
        showedWhereItWas = true
        if let id = vault.noteSelection, vault.index.notesByID[id] != nil { column = .detail }
        else if vault.sidebarSelection != nil { column = .content }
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

    var body: some View {
        GeometryReader { proxy in
            SidebarList(folders: vault.folderTree, tags: vault.index.tags, open: { vault.sidebarSelection = $0; open() },
                        refresh: { vault.rescan() }, bottomInset: proxy.safeAreaInsets.bottom,
                        expanded: vault.savedSidebarExpansion, expansionChanged: vault.saveSidebarExpansion,
                        folderActions: FolderActions(newNote: { vault.newNote(inFolder: $0) }, newFolder: { newFolderParent = $0 },
                                                     sortFolders: vault.sortFolders))
                .newFolderAlert(in: $newFolderParent)
                .ignoresSafeArea()   // the list runs under the navigation bar (which is how its large title follows it) and the bar below
        }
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
                Menu("Vault", systemImage: "ellipsis") {
                    Button("Choose Another Folder…", systemImage: "folder", action: choosesFolder)
                    Button("Reload", systemImage: "arrow.clockwise") { vault.rescan() }
                }
            }
        }
    }
}
