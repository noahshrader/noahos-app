import SwiftUI

/// A tab of one folder's own, the inbox's or the year's: it opens on the notes of the folder, with the folders in it listed above them (as rows that
/// open their own notes; not in the year's, which is only a shortcut to its notes), and a back arrow only from those, never to a list of folders
/// that holds nothing but this one. The folder open is
/// `folder` (nil for the tab's own), and the stack of screens is made from it (`FolderPath.steps`), so that a note opened from elsewhere shows
/// the folder it is in with the way back to the tab's own. Two columns on an iPad, a stack of screens on an iPhone.
struct FolderTab: View {
    /// The tab's folder.
    let root: String
    /// Whether the folders in it are listed (the inbox's are; the year's shortcut is its notes alone).
    var listsFolders = true
    /// The folder open in it, nil for the tab's own, and the note open from it (`PhoneVault.TabPlace`).
    @Binding var folder: SidebarItem?
    @Binding var note: String?
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            NavigationStack(path: steps) {
                FolderNotes(place: .folder(root), listsFolders: listsFolders, note: $note)
                    .navigationDestination(for: String.self) { FolderNotes(place: .folder($0), listsFolders: listsFolders, note: $note) }
            }
        } detail: {
            NoteDetail(id: note)
        }
        .onAppear { if note != nil { column = .detail } }      // a note chosen before the tab was first shown (a search)
        .onChange(of: root) { folder = nil; note = nil; column = .sidebar }      // the year has turned: the new one's folder
        .onChange(of: note) { _, id in if id != nil { column = .detail } }      // a note opened from elsewhere (a link in the Feed, a search)
    }

    /// The folders opened, from the tab's own down to the one open: opening one adds it, and going back drops it.
    private var steps: Binding<[String]> {
        Binding(get: { folder.map { FolderPath.steps(from: root, to: $0.folderPath) } ?? [] },
                set: { folder = $0.last.map(SidebarItem.folder) })
    }
}

/// The notes of one folder of a tab, and the folders in it.
private struct FolderNotes: View {
    @Environment(PhoneVault.self) private var vault
    let place: SidebarItem
    let listsFolders: Bool
    @Binding var note: String?

    var body: some View {
        NoteListScreen(place: place, groups: vault.groups(for: place), subfolders: listsFolders ? vault.folderTree.folders(in: place.folderPath) : [], selection: $note)
    }
}
