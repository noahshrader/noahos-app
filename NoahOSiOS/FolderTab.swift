import SwiftUI

/// A tab of one folder's own (the inbox's, the planner's): it opens on the notes of the folder, with the folders in it listed above them (`ChildFolderSection`,
/// whether or not child folders are shown in the Notes tab: there is no sidebar here to reach them from), and a back arrow only from those, never
/// to a list of folders that holds nothing but this one. The folder open is `folder` (nil for the tab's own), and the stack of screens is made
/// from it (`FolderPath.steps`), so that a note opened from elsewhere shows the folder it is in with the way back to the tab's own. Two columns
/// on an iPad, a stack of screens on an iPhone.
struct FolderTab: View {
    /// The tab's folder.
    let root: String
    /// The folder open in it, nil for the tab's own, and the note open from it (`PhoneVault.TabPlace`): a note is open from it once one is opened from elsewhere (a search, a link).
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
        .onAppear { if note != nil { column = .detail } }      // a note chosen before the tab was first shown (a search)
        .onChange(of: root) { folder = nil; note = nil; column = .sidebar }      // another folder is the tab's
        .onChange(of: note) { _, id in if id != nil { column = .detail } }      // a note opened from elsewhere (a link in the Feed, a search)
    }

    /// The folders opened, from the tab's own down to the one open: opening one adds it, and going back drops it.
    private var steps: Binding<[String]> {
        Binding(get: { folder.map { FolderPath.steps(from: root, to: $0.folderPath) } ?? [] },
                set: { folder = $0.last.map(SidebarItem.folder) })
    }
}

/// The notes of one folder, and the folders in it, as a screen of a stack (the tabs of one folder's own, and the Notes tab for the folders opened from a list):
/// `open` is what a folder tapped in it does.
struct FolderNotes: View {
    @Environment(PhoneVault.self) private var vault
    let place: SidebarItem
    let open: (_ folder: String) -> Void
    @Binding var note: String?

    var body: some View {
        NoteListScreen(place: place, groups: vault.groups(for: place), childFolders: vault.folderTree.children(of: place), openFolder: open, selection: $note)
    }
}
