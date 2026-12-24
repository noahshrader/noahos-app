import SwiftUI

/// The Notes tab: the vault's folders (all but the year's and the inbox's, which have tabs of their own, `FolderTab`) and its tags.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        FolderBrowser(roots: vault.sidebarFolders, tags: vault.index.tags, folder: $vault.sidebarSelection, steps: $vault.sidebarSteps, note: $vault.noteSelection, groups: vault.noteGroups)
    }
}

/// The Notes tab's screens: the vault's folders and tags, then the notes of the one chosen, then the note: three columns on an iPad, a stack of
/// three screens on an iPhone. A folder opened from the notes of another is one more screen, slid to as the others are, with the way back to the
/// one it was opened from. (The tabs of one folder's own are `FolderTab`.)
struct FolderBrowser: View {
    @Environment(PhoneVault.self) private var vault
    /// The folders it lists, and the tags.
    let roots: [FolderNode]
    let tags: [TagCount]
    /// What is chosen: the folder (or tag) whose notes are listed, and the note open.
    @Binding var folder: SidebarItem?
    /// The folders opened from its notes, one inside the other (`PhoneVault.sidebarSteps`).
    @Binding var steps: [String]
    @Binding var note: String?
    /// The chosen folder's notes in their groups.
    let groups: [NoteGroup]
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            FolderSidebar(roots: roots, tags: tags, open: { folder = $0; column = .content })
        } content: {
            NavigationStack(path: $steps) {
                NoteListScreen(place: folder, groups: groups, childFolders: vault.folderTree.children(of: folder),
                               openFolder: { steps.append($0) }, selection: $note)
                    .navigationDestination(for: String.self) { path in
                        FolderNotes(place: .folder(path), open: { steps.append($0) }, note: $note)
                    }
            }
        } detail: {
            NoteDetail(id: note)
        }
        .showingDetail(of: note, in: $column, otherwise: .content)
        .task(id: vault.index.notes.count) {
            // a vault with no folders has no sidebar worth showing: go straight to its notes
            if vault.folderTree.isEmpty, folder == .allNotes { column = .content }
        }
    }
}

extension View {
    /// Keeps a split view's compact column with the note: the detail while a note is open (one chosen before the tab was shown, or opened from elsewhere, a link or a search),
    /// and `list` once there is none, if the detail was showing: a note that is closed (deleted, moved, or let go of by the list) leaves the screen that held it, which
    /// would otherwise stay, and a folder opened from the list would come up as an empty "No note selected".
    func showingDetail(of note: String?, in column: Binding<NavigationSplitViewColumn>, otherwise list: NavigationSplitViewColumn) -> some View {
        onAppear { if note != nil { column.wrappedValue = .detail } }
            .onChange(of: note) { _, id in
                if id != nil { column.wrappedValue = .detail } else if column.wrappedValue == .detail { column.wrappedValue = list }
            }
    }
}

/// The note open in a tab's reader, or a prompt to choose one.
struct NoteDetail: View {
    @Environment(PhoneVault.self) private var vault
    let id: String?

    var body: some View {
        if let id, let note = vault.index.notesByID[id] {
            NoteEditorScreen(note: note)
        } else {
            ContentUnavailableView("No note selected", systemImage: "doc.text")
        }
    }
}

/// The Notes tab's folders in the order the vault keeps them, and the tags. (There is no list of every note, as on the Mac.)
private struct FolderSidebar: View {
    @Environment(PhoneVault.self) private var vault
    let roots: [FolderNode]
    let tags: [TagCount]
    /// Chooses what was tapped and shows its notes.
    let open: (SidebarItem) -> Void
    /// The folder a new folder is being named in.
    @State private var newFolderParent: String?
    /// The folder being renamed.
    @State private var folderToRename: String?
    /// The folder the person has asked to delete, and has not yet answered the question about.
    @State private var folderToDelete: String?

    var body: some View {
        GeometryReader { proxy in
            SidebarList(folders: roots, tags: tags, open: open,
                        refresh: { vault.reload() }, bottomInset: proxy.safeAreaInsets.bottom,
                        expanded: vault.savedSidebarExpansion, expansionChanged: vault.saveSidebarExpansion,
                        folderActions: FolderActions(inbox: vault.state.inbox, newNote: { vault.newNote(inFolder: $0) }, newFolder: { newFolderParent = $0 }, rename: { folderToRename = $0 }, move: { vault.moveFolder($0, into: $1) },
                                                     sortFolders: vault.sortFolders, requestDelete: { folderToDelete = $0 }))
                .newFolderAlert(in: $newFolderParent)
                .renameFolderAlert(of: $folderToRename)
                .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { vault.trashFolder($0) }
                .ignoresSafeArea()   // the list runs under the navigation bar (which is how its large title follows it) and the tab bar below
        }
        .navigationTitle("Notes")
        .overlay(alignment: .bottom) {
            if let message = vault.errorMessage { Text(message).foregroundStyle(.red).padding() }
        }
        .toolbar {
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {      // right of search; the Feed has a back arrow to the notes
                NavigationLink { FeedScreen() } label: { Label(RightSidebarTab.feed.title, systemImage: RightSidebarTab.feed.symbol) }
            }
        }
    }
}
