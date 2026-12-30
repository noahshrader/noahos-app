import SwiftUI

/// A tab of one folder's own (the inbox's, the planner's): it opens on the notes of the folder, with the folders in it listed under them (`ChildFolderSection`,
/// whether or not child folders are shown in the Notes tab: there is no sidebar here to reach them from), and a back arrow only from those, never
/// to a list of folders that holds nothing but this one. The folder open is `folder` (nil for the tab's own), and the stack of screens is made
/// from it (`FolderPath.steps`), so that a note opened from elsewhere shows the folder it is in with the way back to the tab's own. Two columns
/// on an iPad, a stack of screens on an iPhone.
struct FolderTab: View {
    /// The tab's folder.
    let root: String
    /// The folder open in it, nil for the tab's own, and the note open from it (`PhoneWorkspace.TabPlace`): a note is open from it once one is opened from elsewhere (a search, a link).
    @Binding var folder: SidebarItem?
    @Binding var note: String?
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            NavigationStack(path: steps) {
                FolderNotes(place: .folder(root), open: { folder = .folder($0) }, note: $note)
                    .navigationDestination(for: String.self) { FolderNotes(place: .folder($0), open: { folder = .folder($0) }, note: $note) }
            }
        } detail: {
            NoteDetail(id: note)
        }
        .showingDetail(of: $note, in: $column, otherwise: .sidebar)
        .paperPage()
        .onChange(of: root) { folder = nil; note = nil; column = .sidebar }      // another folder is the tab's
    }

    /// The folders opened, from the tab's own down to the one open: opening one adds it, and going back drops it.
    private var steps: Binding<[String]> {
        Binding(get: { folder.map { FolderPath.steps(from: root, to: $0.folderPath) } ?? [] },
                set: { folder = $0.last.map(SidebarItem.folder) })
    }
}

/// A tab of one folder's own as a screen (the Inbox's, the Planner's): the folder's `FolderTab` at the place the workspace keeps for it (`PhoneWorkspace.TabPlace`), and until the
/// folder is there, what `missing` says of it.
struct FolderTabScreen<Missing: View>: View {
    @Environment(PhoneWorkspace.self) private var workspace
    /// The tab's folder, nil while it is not in the workspace.
    let folder: FolderNode?
    @Binding var place: PhoneWorkspace.TabPlace
    @ViewBuilder let missing: Missing

    var body: some View {
        if workspace.workspaceURL == nil {
            NavigationStack { NeedsWorkspace() }
        } else if let folder {
            FolderTab(root: folder.id, folder: $place.folder, note: $place.note)
        } else {
            NavigationStack { missing.toolbar { SearchToolbarItem() } }
        }
    }
}

/// The notes of one folder, and the folders in it, as a screen of a stack (a folder tab's, and the Notes tab's for the folders opened from a list): `open` is what a folder tapped in it does.
struct FolderNotes: View {
    @Environment(PhoneWorkspace.self) private var workspace
    let place: SidebarItem
    let open: (_ folder: String) -> Void
    @Binding var note: String?

    var body: some View {
        NoteListScreen(place: place, groups: workspace.groups(for: place), childFolders: workspace.folderTree.children(of: place), openFolder: open, selection: $note)
    }
}
