import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var tagsExpanded = false
    /// The folders' and tags' selection, in both lists.
    private var selection: Binding<SidebarItem?> {
        Binding(get: { store.sidebarSelection }, set: { NoteKeyboard.leave(); store.choose($0) })
    }

    var body: some View {
        @Bindable var store = store
        let sections = store.state.sidebarSections(of: store.folderTree)      // the inbox's and the planner's folders are shown above the folders, in place of where they are
        VStack(spacing: 0) {
            // Its own row, not an inset on the list: the system draws a lighter band behind an inset over a list.
            HStack {
                Text("NoahOS").font(.title2.weight(.semibold))
                Spacer()
                HStack(spacing: HeaderIcon.spacing) {
                    HeaderIconButton(title: Scratchpad.name, systemImage: Scratchpad.symbol, help: "Open the Scratchpad in a window") { store.openScratchpadWindow(using: openWindow) }
                        .disabled(Scratchpad.note(in: store.index) == nil)      // the vault makes it when it is opened (`ensureScratchpad`)
                    HeaderIconButton(title: "New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder() }
                }
            }
            .padding(.leading, 20).padding(.trailing, 14)   // the title lines up with the traffic lights above it
            .padding(.top, 14).padding(.bottom, 10)
            List(selection: selection) {
                Section {
                    // The inbox's folder and the planner's, in that order, are the first rows of the folders: they are not dragged, and nothing is dropped above them (a row that
                    // is not in a level's rows has no place between its folders).
                    ForEach(sections.pinned, id: \.folder.id) { FolderItem(folder: $0.folder, systemImage: $0.symbol, isPinned: true, tag: SidebarItem.folder) }
                    if let children = sections.inbox?.children {      // the folders in the inbox's folder, which its row does not open out
                        FolderRows(folders: children, parent: store.state.inbox.folder, tag: SidebarItem.folder)
                    }
                    FolderRows(folders: sections.others, parent: "", tag: SidebarItem.folder)
                }

                if !store.index.tags.isEmpty {
                    Section {
                        DisclosureGroup("Tags", isExpanded: $tagsExpanded) {
                            ForEach(store.index.tags) { tag in
                                Label { Text(tag.name) } icon: { SidebarIcon(systemImage: "number") }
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
        if store.newFolderParent == parent { NewFolderRow() }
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
    /// The row is kept at the top (`PinnedFolder`): it is not dragged.
    var isPinned = false
    /// What the row selects in its list, given the folder's path.
    let tag: (String) -> Tag
    @State private var isTargeted = false
    @Environment(VaultStore.self) private var store

    var body: some View {
        if folder.children != nil || store.newFolderParent == folder.id {      // a folder that does not open out does while a folder is named in it
            DisclosureGroup(isExpanded: Binding(get: { store.isFolderExpanded(folder.id) }, set: { store.setFolderExpanded(folder.id, $0) })) { FolderRows(folders: folder.children ?? [], parent: folder.id, tag: tag) } label: { FolderRow(folder: folder, systemImage: systemImage, isPinned: isPinned, isTargeted: $isTargeted).tag(tag(folder.id)) }
                .dropHighlight(isTargeted)
        } else {
            FolderRow(folder: folder, systemImage: systemImage, isPinned: isPinned, isTargeted: $isTargeted).tag(tag(folder.id))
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
        RoundedRectangle(radius: Radius.row)
            .fill(Color.accentColor.opacity(0.25))
            .overlay(RoundedRectangle(radius: Radius.row).strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5))
            .padding(.horizontal, 10)         // the sidebar's selection highlight is inset this far from the edges
    }
}

private struct FolderRow: View {
    @Environment(VaultStore.self) private var store
    let folder: FolderNode
    let systemImage: String
    let isPinned: Bool
    @Binding var isTargeted: Bool
    /// What is typed in the field while the name is edited.
    @State private var name = ""
    @FocusState private var isTyping: Bool

    private var isRenaming: Bool { store.renamingFolder == folder.id }
    /// How far the system's own count (the other rows') ends from the row's edge.
    private static let systemBadgeInset: CGFloat = 3.5
    /// The inbox's count is a badge, in place of the plain number the other rows have.
    private var isInbox: Bool { store.state.inbox.place == .folder(folder.id) }

    var body: some View {
        let isMoving = store.pendingFolderMove.map { !$0.isRename && $0.newPath == folder.id } ?? false      // a rename shows at once, as it will be
        label
            .badge(isInbox ? 0 : folder.ownCount)   // what its list shows
            .opacity(isMoving ? 0.5 : 1)
            .overlay(alignment: .trailing) { if isMoving { ProgressView().controlSize(.small) } }
            .draggableAndDroppableUnlessPinned(isPinned, FolderDrag(path: folder.id)) { drags in store.drop(drags, into: folder.id) } isTargeted: { isTargeted = $0 }
            .onChange(of: isRenaming) { _, renaming in if renaming { name = folder.name; isTyping = true } }
            .onChange(of: isTyping) { _, typing in if !typing && isRenaming { store.renameFolder(folder.id, to: name) } }      // clicking elsewhere ends the edit as Return does
            .contextMenu {
                FolderMenuItems(folder: folder, tree: store.folderTree, inbox: store.state.inbox, renameTitle: "Rename", newFolderTitle: "New Folder",
                                newNote: { store.newNote(inFolder: folder.id) }, newFolder: { store.beginNewFolder(in: folder.id) },
                                rename: { store.beginRenameFolder(folder.id) }, move: { store.moveFolder(folder.id, into: $0) },
                                sortFolders: { store.sortFolders(in: folder.id, names: $0, ascending: $1) }, requestDelete: { store.folderToDelete = folder.id })
            }
    }

    /// The folder's name, or, while it is renamed, the field it is typed in: Return keeps it, Escape leaves it as it was.
    @ViewBuilder private var label: some View {
        if isRenaming {
            InlineNameField(systemImage: systemImage, name: $name, isFocused: $isTyping,
                            submit: { store.renameFolder(folder.id, to: name) }, cancel: { store.renamingFolder = nil })
        } else {
            HStack {
                Label { Text(folder.name) } icon: { SidebarIcon(systemImage: systemImage) }
                if isInbox {
                    Spacer(minLength: 0)
                    CountBadge(count: folder.ownCount).padding(.trailing, Self.systemBadgeInset)      // it ends where the other rows' numbers do
                }
            }
        }
    }
}

/// A sidebar row's icon in the colour of its text, as the phone's are: white on the highlight of the chosen row, which is the accent.
private struct SidebarIcon: View {
    @Environment(\.backgroundProminence) private var prominence
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage).foregroundStyle(prominence == .increased ? Color.white : Color.primary)
    }
}

/// A folder's name typed in its row: Return submits it, Escape leaves it.
private struct InlineNameField: View {
    let systemImage: String
    @Binding var name: String
    var isFocused: FocusState<Bool>.Binding
    let submit: () -> Void
    let cancel: () -> Void

    var body: some View {
        Label {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .onSubmit(submit)
                .onExitCommand(perform: cancel)
        } icon: { SidebarIcon(systemImage: systemImage) }
    }
}

/// The row a new folder is named in, first among its parent's folders: Return makes the folder, and so does leaving the field with a name typed; Escape, or leaving it with
/// none, leaves it unmade (`VaultStore.finishNewFolder`). It is not selectable: the folder is chosen once it is made.
private struct NewFolderRow: View {
    @Environment(VaultStore.self) private var store
    @State private var name = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        InlineNameField(systemImage: "folder", name: $name, isFocused: $isTyping,
                        submit: { store.finishNewFolder(named: name) }, cancel: { store.newFolderParent = nil })
            .onAppear { isTyping = true }
            .onChange(of: isTyping) { _, typing in if !typing { store.finishNewFolder(named: name) } }      // clicking elsewhere ends the edit as Return does
    }
}

private extension View {
    /// The folder can be dragged, and folders dropped on it to move them into it, unless its row is one kept at the top (the inbox's, which is kept as it is, and the
    /// planner's).
    @ViewBuilder func draggableAndDroppableUnlessPinned(_ isPinned: Bool, _ drag: FolderDrag, drop: @escaping ([FolderDrag]) -> Bool,
                                                        isTargeted: @escaping (Bool) -> Void) -> some View {
        if isPinned {
            self
        } else {
            draggable(drag).dropDestination(for: FolderDrag.self, action: { drags, _ in drop(drags) }, isTargeted: isTargeted)
        }
    }
}
