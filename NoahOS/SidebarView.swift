import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(VaultStore.self) private var store
    @State private var tagsExpanded = false
    /// The room Home's row has: a sidebar row, the list's own room above it, and below it as much as the folders' list has above its first row,
    /// so that the line between them has the same room on both sides.
    private static let homeHeight: CGFloat = 52
    /// What each row under Home adds to it.
    private static let rowHeight: CGFloat = 28

    /// What the list under the title selects: Home's page, or a folder (the year's, or the inbox's).
    private enum Pinned: Hashable { case home, folder(SidebarItem) }

    /// The folders' and tags' selection: none while Home is shown, and none when what is selected is the inbox's folder.
    private var selection: Binding<SidebarItem?> {
        Binding(get: { store.isHomeShown ? nil : store.sidebarSelection }, set: { store.choose($0) })
    }

    /// Home and the folders under it: what is selected of them, as the list under the title has it. A row that is not in the list is not
    /// selected in it, so each list shows what is its own.
    private var pinnedSelection: Binding<Pinned?> {
        Binding(get: { store.isHomeShown ? .home : store.sidebarSelection.map(Pinned.folder) },
                set: { switch $0 { case .home?: store.showHome(); case .folder(let place)?: store.choose(place); case nil: break } })
    }

    /// The tag of a folder's row in the list under the title.
    private func pinned(_ path: String) -> Pinned { .folder(.folder(path)) }

    /// The rows the year's folder and the folders open in it take in the list under the title.
    private func rows(of node: FolderNode) -> Int {
        1 + (store.isFolderExpanded(node.id) ? (node.children ?? []).reduce(0) { $0 + rows(of: $1) } : 0)
    }

    var body: some View {
        @Bindable var store = store
        let (year, rest) = store.folderTree.separatingFolder(store.state.yearFolder())     // the year's folder is shown under Home, not where it is
        let (inbox, others) = rest.separatingInbox(store.state.inbox)
        VStack(spacing: 0) {
            // Its own row, not an inset on the list: the system draws a lighter band behind an inset over a list.
            HStack(spacing: 6) {
                Text("NoahOS").font(.title2.weight(.semibold))
                Spacer()
                HeaderIconButton(title: "Search", systemImage: "magnifyingglass", help: "Search notes") { store.presentSearch() }
                HeaderIconButton(title: "New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder(in: store.currentFolder) }
            }
            .padding(.leading, 20).padding(.trailing, 14)   // the title lines up with the traffic lights above it
            .padding(.top, 14).padding(.bottom, 10)
            // Home, and under it the year's folder and the inbox's folder, stay where they are while the folders roll under the line below them. A
            // list of its own, so that their rows are the sidebar's own (the same selection, the same size) and are chosen like the rows below.
            List(selection: pinnedSelection) {
                Label("Home", systemImage: "house").tag(Pinned.home)
                if let year { FolderItem(folder: year, systemImage: "calendar", tag: pinned) }       // opens out like any folder
                if let inbox { FolderItem(folder: FolderNode(id: inbox.id, name: inbox.name, children: nil, count: inbox.count, ownCount: inbox.ownCount), systemImage: "tray", tag: pinned) }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: Self.homeHeight + Self.rowHeight * CGFloat((year.map(rows) ?? 0) + (inbox == nil ? 0 : 1)))
            Divider()
            List(selection: selection) {
                if let children = inbox?.children {      // the folders in the inbox's folder, which its row does not open out
                    Section { FolderRows(folders: children, parent: store.state.inbox.folder, tag: SidebarItem.folder) }
                }
                Section {
                    FolderRows(folders: others, parent: "", tag: SidebarItem.folder)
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
            .scrollContentBackground(.hidden)         // the window's own surface shows through
            .background(SidebarDropGuard())
            .background(RowDoubleClick {      // the first click of it selected the row: a folder's name can be edited
                if case .folder(let path)? = store.sidebarSelection { store.beginRenameFolder(path) }
            })
        }
        .confirmingDeletion(of: $store.folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { store.trashFolder($0) }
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
    /// Dropped on a folder: moved into it.
    func drop(_ drags: [FolderDrag], into parent: String) -> Bool {
        guard let drag = drags.first else { return false }
        return moveFolder(drag.path, into: parent)
    }
}

/// One level of the folder tree. Folders can be dragged into a different order within their level, into another folder
/// (drop on it), or out to another level (drop between its folders). The order is
/// saved with the vault; moving into another folder moves it on disk, with links updated.
private struct FolderRows<Tag: Hashable>: View {
    @Environment(VaultStore.self) private var store
    let folders: [FolderNode]
    let parent: String
    /// What a folder's row selects in its list, given the folder's path.
    let tag: (String) -> Tag

    var body: some View {
        ForEach(folders) { folder in FolderItem(folder: folder, tag: tag) }
        .dropDestination(for: FolderDrag.self) { drags, offset in place(drags, at: offset) }
    }

    /// Dropped between this level's folders, at slot `offset`: reordered if it came from this level, else moved here.
    private func place(_ drags: [FolderDrag], at offset: Int) {
        guard let path = drags.first?.path else { return }
        let names = folders.map(\.name)
        if FolderPath.parent(of: path) == parent, let from = names.firstIndex(of: FolderPath.name(of: path)) {
            store.moveFolders(in: parent, names: names, from: IndexSet(integer: from), to: offset)
        } else {
            store.moveFolder(path, into: parent, placement: (names: names, index: offset))
        }
    }
}

/// A folder row, and its subfolders when it has any. A folder being dragged over it gets the row's own background, drawn
/// by the list at exactly the size of the selection highlight, tinted and outlined so it is plain the folder will go inside.
private struct FolderItem<Tag: Hashable>: View {
    let folder: FolderNode
    var systemImage = "folder"
    /// What the row selects in its list, given the folder's path.
    let tag: (String) -> Tag
    @State private var isTargeted = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let children = folder.children {
            DisclosureGroup(isExpanded: Binding(get: { store.isFolderExpanded(folder.id) }, set: { store.setFolderExpanded(folder.id, $0) })) { FolderRows(folders: children, parent: folder.id, tag: tag) } label: { FolderRow(folder: folder, systemImage: systemImage, isTargeted: $isTargeted).tag(tag(folder.id)) }
                .dropHighlight(isTargeted)
        } else {
            FolderRow(folder: folder, systemImage: systemImage, isTargeted: $isTargeted).tag(tag(folder.id))
                .dropHighlight(isTargeted)
        }
    }
}

private extension View {
    /// A folder row under a dragged folder: its own background, drawn by the list, in place of none.
    func dropHighlight(_ isTargeted: Bool) -> some View { listRowBackground(isTargeted ? DropHighlight() : nil) }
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
    let systemImage: String
    @Binding var isTargeted: Bool
    /// What is typed in the field while the name is edited.
    @State private var name = ""
    @FocusState private var isTyping: Bool

    private var isRenaming: Bool { store.renamingFolder == folder.id }

    var body: some View {
        let isMoving = store.pendingFolderMove.map { !$0.isRename && $0.newPath == folder.id } ?? false      // a rename shows at once, as it will be
        label
            .badge(folder.ownCount)   // what its list shows
            .opacity(isMoving ? 0.5 : 1)
            .overlay(alignment: .trailing) { if isMoving { ProgressView().controlSize(.small) } }
            .draggable(FolderDrag(path: folder.id))
            .dropDestination(for: FolderDrag.self) { drags, _ in store.drop(drags, into: folder.id) } isTargeted: { isTargeted = $0 }
            .onChange(of: isRenaming) { _, renaming in if renaming { name = folder.name; isTyping = true } }
            .onChange(of: isTyping) { _, typing in if !typing && isRenaming { store.renameFolder(folder.id, to: name) } }      // clicking elsewhere ends the edit as Return does
            .contextMenu {
                Button("New Note", systemImage: "square.and.pencil") { store.newNote(inFolder: folder.id) }
                Button("New Folder…", systemImage: "folder.badge.plus") { store.beginNewFolder(in: folder.id) }
                Button("Rename", systemImage: "pencil") { store.beginRenameFolder(folder.id) }
                MoveMenu(destinations: store.folderTree.destinations(forMoving: folder.id)) { store.moveFolder(folder.id, into: $0) }
                if let names = folder.children?.map(\.name) {   // only a folder that has folders in it has an order to change
                    Menu("Sort Folders", systemImage: "arrow.up.arrow.down") {
                        Button("Name (A to Z)") { store.sortFolders(in: folder.id, names: names, ascending: true) }
                        Button("Name (Z to A)") { store.sortFolders(in: folder.id, names: names, ascending: false) }
                    }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { store.folderToDelete = folder.id }
            }
    }

    /// The folder's name, or, while it is renamed, the field it is typed in: Return keeps it, Escape leaves it as it was.
    @ViewBuilder private var label: some View {
        if isRenaming {
            Label {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($isTyping)
                    .onSubmit { store.renameFolder(folder.id, to: name) }
                    .onExitCommand { store.renamingFolder = nil }
            } icon: { Image(systemName: systemImage) }
        } else {
            Label(folder.name, systemImage: systemImage)
        }
    }
}
