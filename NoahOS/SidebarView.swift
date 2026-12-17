import SwiftUI

struct SidebarView: View {
    @Environment(VaultStore.self) private var store
    @State private var tagsExpanded = false

    var body: some View {
        @Bindable var store = store
        List(selection: $store.sidebarSelection) {
            Label("All Notes", systemImage: "note.text")
                .badge(store.index.notes.count)
                .tag(SidebarItem.allNotes)

            Section("Folders") {
                FolderRows(folders: store.folderTree, parent: "")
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

/// One level of the folder tree. Folders can be dragged into a different order within their level; the order is saved
/// with the vault and the folders on disk are not touched.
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
        .onMove { store.moveFolders(in: parent, names: folders.map(\.name), from: $0, to: $1) }
    }

    private func row(_ folder: FolderNode) -> some View {
        Label(folder.name, systemImage: "folder")
            .badge(folder.count)
            .tag(SidebarItem.folder(folder.id))
            .contextMenu {
                Button("New Note", systemImage: "square.and.pencil") { store.newNote(inFolder: folder.id) }
                Button("New Folder…", systemImage: "folder.badge.plus") { store.beginNewFolder(in: folder.id) }
            }
    }
}
