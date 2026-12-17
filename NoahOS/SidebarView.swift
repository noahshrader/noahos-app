import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(VaultStore.self) private var store
    @State private var tagsExpanded = false

    var body: some View {
        @Bindable var store = store
        List(selection: $store.sidebarSelection) {
            Label("All Notes", systemImage: "note.text")
                .badge(store.index.notes.count)
                .tag(SidebarItem.allNotes)

            Section {
                FolderRows(folders: store.folderTree, parent: "")
            } header: {
                Text("Folders").dropDestination(for: FolderDrag.self) { drags, _ in store.drop(drags, into: "") }   // out to the top level
            }

            if !store.index.tags.isEmpty {
                Section {
                    DisclosureGroup("Tags", isExpanded: $tagsExpanded) {
                        ForEach(store.index.tags) { tag in
                            Label(tag.name, systemImage: "number")
                                .badge(tag.count)
                                .tag(SidebarItem.tag(tag.name))
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .toolbar {
            ToolbarItem {
                Button { store.beginNewFolder(in: store.currentFolder) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .help("New folder")
            }
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 320)
    }
}

/// A folder being dragged: its path in the vault.
private struct FolderDrag: Codable, Transferable {
    let path: String
    /// JSON, a system type, so the drop needs no type declared in the app's Info.plist; anything that does not decode as a
    /// folder path is ignored.
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}

private extension VaultStore {
    /// Dropped on a folder (or on the "Folders" heading, for the top level): moved into it.
    func drop(_ drags: [FolderDrag], into parent: String) -> Bool {
        guard let drag = drags.first else { return false }
        guard parent != drag.path, !parent.hasPrefix(drag.path + "/") else { return false }       // not into itself
        moveFolder(drag.path, into: parent)
        return true
    }
}

/// One level of the folder tree. Folders can be dragged into a different order within their level, into another folder
/// (drop on it), or out to another level (drop between its folders, or on the heading for the top level). The order is
/// saved with the vault; moving into another folder moves it on disk, with links updated.
private struct FolderRows: View {
    @Environment(VaultStore.self) private var store
    let folders: [FolderNode]
    let parent: String

    var body: some View {
        ForEach(folders) { folder in
            if let children = folder.children {
                DisclosureGroup { FolderRows(folders: children, parent: folder.id) } label: { row(folder) }
            } else {
                row(folder)
            }
        }
        .dropDestination(for: FolderDrag.self) { drags, offset in place(drags, at: offset) }
    }

    private func row(_ folder: FolderNode) -> some View {
        Label(folder.name, systemImage: "folder")
            .badge(folder.count)
            .tag(SidebarItem.folder(folder.id))
            .draggable(FolderDrag(path: folder.id))
            .dropDestination(for: FolderDrag.self) { drags, _ in store.drop(drags, into: folder.id) }
            .contextMenu {
                Button("New Note", systemImage: "square.and.pencil") { store.newNote(inFolder: folder.id) }
                Button("New Folder…", systemImage: "folder.badge.plus") { store.beginNewFolder(in: folder.id) }
            }
    }

    /// Dropped between this level's folders, at slot `offset`: reordered if it came from this level, else moved here.
    private func place(_ drags: [FolderDrag], at offset: Int) {
        guard let path = drags.first?.path, parent != path, !parent.hasPrefix(path + "/") else { return }
        let names = folders.map(\.name)
        if (path as NSString).deletingLastPathComponent == parent, let from = names.firstIndex(of: (path as NSString).lastPathComponent) {
            store.moveFolders(in: parent, names: names, from: IndexSet(integer: from), to: offset)
        } else {
            store.moveFolder(path, into: parent, placement: (names: names, index: offset))
        }
    }
}
