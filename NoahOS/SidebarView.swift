import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(VaultStore.self) private var store
    @State private var tagsExpanded = false

    var body: some View {
        @Bindable var store = store
        List(selection: $store.sidebarSelection) {
            Section {
                FolderRows(folders: store.folderTree, parent: "")
            } header: {
                FoldersHeader()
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
        .safeAreaInset(edge: .top, spacing: 0) {
            Text("NoahOS")
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 10).padding(.bottom, 8)
        }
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
        ForEach(folders) { folder in FolderItem(folder: folder) }
        .dropDestination(for: FolderDrag.self) { drags, offset in place(drags, at: offset) }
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

/// A folder row, and its subfolders when it has any. A folder being dragged over it gets the row's own background, drawn
/// by the list at exactly the size of the selection highlight, tinted and outlined so it is plain the folder will go inside.
private struct FolderItem: View {
    let folder: FolderNode
    @State private var isTargeted = false

    var body: some View {
        if let children = folder.children {
            DisclosureGroup { FolderRows(folders: children, parent: folder.id) } label: { FolderRow(folder: folder, isTargeted: $isTargeted) }
                .listRowBackground(isTargeted ? DropHighlight() : nil)
        } else {
            FolderRow(folder: folder, isTargeted: $isTargeted)
                .listRowBackground(isTargeted ? DropHighlight() : nil)
        }
    }
}

private struct DropHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.accentColor.opacity(0.25))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5))
            .padding(.horizontal, 10)         // the sidebar's selection highlight is inset this far from the edges
    }
}

private struct FolderRow: View {
    @Environment(VaultStore.self) private var store
    let folder: FolderNode
    @Binding var isTargeted: Bool

    var body: some View {
        let isMoving = store.pendingFolderMove?.newPath == folder.id
        Label(folder.name, systemImage: "folder")
            .badge(folder.count)
            .opacity(isMoving ? 0.5 : 1)
            .overlay(alignment: .trailing) { if isMoving { ProgressView().controlSize(.small) } }
            .tag(SidebarItem.folder(folder.id))
            .draggable(FolderDrag(path: folder.id))
            .dropDestination(for: FolderDrag.self) { drags, _ in store.drop(drags, into: folder.id) } isTargeted: { isTargeted = $0 }
            .contextMenu {
                Button("New Note", systemImage: "square.and.pencil") { store.newNote(inFolder: folder.id) }
                Button("New Folder…", systemImage: "folder.badge.plus") { store.beginNewFolder(in: folder.id) }
            }
    }
}

/// The "Folders" heading: a folder dropped on it goes to the top level.
private struct FoldersHeader: View {
    @Environment(VaultStore.self) private var store
    @State private var isTargeted = false

    var body: some View {
        Text("Folders")
            .padding(.vertical, 2).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(isTargeted ? 0.25 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(isTargeted ? 0.9 : 0), lineWidth: 1.5))
            .padding(.vertical, -2).padding(.horizontal, -6)
            .dropDestination(for: FolderDrag.self) { drags, _ in store.drop(drags, into: "") } isTargeted: { isTargeted = $0 }
    }
}
