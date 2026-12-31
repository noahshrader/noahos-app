import SwiftUI

/// The Notes tab: the workspace's folders (the planner's and the inbox's have screens of their own: the Planner tab, the Inbox in More), and its tags.
struct WorkspaceSplitView: View {
    @Environment(PhoneWorkspace.self) private var workspace

    var body: some View {
        @Bindable var workspace = workspace
        FolderBrowser(roots: workspace.sidebarFolders, tags: workspace.index.tags, folder: $workspace.sidebarSelection, steps: $workspace.sidebarSteps, note: $workspace.noteSelection, groups: workspace.noteGroups)
    }
}

/// The Notes tab's screens: the workspace's folders and tags, then the notes of the one chosen, then the note: three columns on an iPad, a stack of
/// three screens on an iPhone. A folder opened from the notes of another is one more screen, slid to as the others are, with the way back to the
/// one it was opened from.
struct FolderBrowser: View {
    @Environment(PhoneWorkspace.self) private var workspace
    /// The folders it lists, and the tags.
    let roots: [FolderNode]
    let tags: [TagCount]
    /// What is chosen: the folder (or tag) whose notes are listed, and the note open.
    @Binding var folder: SidebarItem?
    /// The folders opened from its notes, one inside the other (`PhoneWorkspace.sidebarSteps`).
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
                NoteListScreen(place: folder, groups: groups, childFolders: workspace.folderTree.children(of: folder),
                               openFolder: { steps.append($0) }, selection: $note)
                    .navigationDestination(for: String.self) { path in
                        FolderNotes(place: .folder(path), open: { steps.append($0) }, note: $note)
                    }
            }
        } detail: {
            NoteDetail(id: note)
        }
        .showingDetail(of: $note, in: $column, otherwise: .content)
        .paperPage()
        #if DEBUG
        .task { if LaunchArguments.value(after: "-devFolder") != nil { column = .content } }      // `-devFolder` shows the folder's notes, not the list of folders
        #endif
        .task(id: workspace.index.notes.count) {
            // a workspace with no folders has no sidebar worth showing: go straight to its notes (not away from a note that is open: that is the detail's)
            if note == nil, workspace.folderTree.isEmpty, folder == .allNotes { column = .content }
        }
    }
}

extension View {
    /// Keeps a split view's compact column and its open note together (`ShowingDetail`).
    func showingDetail(of note: Binding<String?>, in column: Binding<NavigationSplitViewColumn>, otherwise list: NavigationSplitViewColumn) -> some View {
        modifier(ShowingDetail(note: note, column: column, list: list))
    }
}

/// A note is open exactly while its screen is shown: `note` (what is open) and `column` (what is on the screen) are kept in step, so that every choice of a note is a change, and
/// no note is on the screen that nobody chose.
/// - A note chosen (a tap, one chosen before the tab was shown, or one opened from elsewhere, a link or a search) shows the detail.
/// - A note that is closed (deleted, moved, or let go of by the list) leaves the screen that held it, which would otherwise stay, and a folder opened from the list would come up
///   as an empty "No note selected": `list` is the column then.
/// - The detail left by the person (the back button, or a swipe) closes the note, in a stack. On an iPad's columns the detail is always there, and the note stays open when a folder is chosen.
private struct ShowingDetail: ViewModifier {
    @Binding var note: String?
    @Binding var column: NavigationSplitViewColumn
    let list: NavigationSplitViewColumn
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .onAppear { if note != nil { column = .detail } }
            .onChange(of: note) { _, id in
                if id != nil { column = .detail } else if column == .detail { column = list }
            }
            .onChange(of: column) { _, shown in
                if shown != .detail, sizeClass == .compact { note = nil }
            }
    }
}

/// The note open in a tab's reader, or a prompt to choose one.
struct NoteDetail: View {
    @Environment(PhoneWorkspace.self) private var workspace
    let id: String?

    var body: some View {
        if let id, let note = workspace.index.notesByID[id] {
            NoteEditorScreen(note: note)
        } else {
            NoNoteSelectedView().paperPage()
        }
    }
}

/// The Notes tab's folders, in the order the workspace keeps them, and the tags. (There is no list of every note, as on the Mac.)
private struct FolderSidebar: View {
    @Environment(PhoneWorkspace.self) private var workspace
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
                        bottomInset: proxy.safeAreaInsets.bottom,
                        expanded: workspace.savedSidebarExpansion, expansionChanged: workspace.saveSidebarExpansion,
                        folderActions: FolderActions(inbox: workspace.state.inbox, newNote: { workspace.newNote(inFolder: $0) }, newFolder: { newFolderParent = $0 }, rename: { folderToRename = $0 }, move: { workspace.moveFolder($0, into: $1) },
                                                     sortFolders: workspace.sortFolders, requestDelete: { folderToDelete = $0 }))
                .newFolderAlert(in: $newFolderParent)
                .renameFolderAlert(of: $folderToRename)
                .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { workspace.trashFolder($0) }
                .ignoresSafeArea()   // the list runs under the navigation bar (which is how its large title follows it) and the tab bar below
        }
        .navigationTitle("Notes")
        .paperPage()
        .toolbar {
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {      // right of search, in a bubble of its own: named in an alert, at the top of the workspace
                Button("New Folder", systemImage: "folder.badge.plus") { newFolderParent = "" }.barIcon()
            }
        }
    }
}
