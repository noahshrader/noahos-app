import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.typography) private var typography
    @State private var tagsExpanded = false
    /// The room around the rows of the list under the title (its own above the first and below the last), and what each row of it takes: the distance from one sidebar row to the next,
    /// as the list draws them (a row and the space between).
    private static let topRoom: CGFloat = 20, topRowHeight: CGFloat = 32

    /// What the list under the title selects: Home's page, the Feed's, or the planner's or the inbox's folder.
    private enum Top: Hashable { case home, feed, place(SidebarItem) }

    /// The places of the list under the title that are folders: the planner's and the inbox's, which the folders' list under them does not have.
    private func topPlaces(_ sections: WorkspaceState.SidebarSections) -> [SidebarItem] {
        [sections.plannerRow, sections.inboxRow].compactMap { $0.map { .folder($0.folder.id) } }
    }

    /// What is selected of the rows under the title, and of the folders and tags under them. A row that is not in a list is not selected in it, so each shows what is its own.
    private func topSelection(_ sections: WorkspaceState.SidebarSections) -> Binding<Top?> {
        Binding(get: { switch store.shownPage { case .home?: .home; case .feed?: .feed; case nil: store.sidebarSelection.flatMap { topPlaces(sections).contains($0) ? .place($0) : nil } } },
                set: {
                    switch $0 {
                    case .home?: NoteKeyboard.leave(); store.showHome()
                    case .feed?: NoteKeyboard.leave(); store.showFeed()
                    case .place(let place)?: NoteKeyboard.leave(); store.choose(place)
                    case nil: break
                    }
                })
    }

    private func foldersSelection(_ sections: WorkspaceState.SidebarSections) -> Binding<SidebarItem?> {
        Binding(get: { store.isPageShown || store.sidebarSelection.map(topPlaces(sections).contains) == true ? nil : store.sidebarSelection },
                set: { NoteKeyboard.leave(); store.choose($0) })
    }

    var body: some View {
        @Bindable var store = store
        let sections = store.state.sidebarSections(of: store.folderTree)      // the planner's and the inbox's folders are shown under Home, in place of where they are
        VStack(spacing: 0) {
            // Its own row, not an inset on the list: the system draws a lighter band behind an inset over a list.
            HStack {
                Text("NoahOS").font(typography.font(.sidebarTitle))
                Spacer()
                HStack(spacing: HeaderIcon.spacing) {
                    HeaderIconButton(title: Scratchpad.name, systemImage: Scratchpad.symbol, help: "Open the Scratchpad in a window") { store.openScratchpadWindow(using: openWindow) }
                        .disabled(Scratchpad.note(in: store.index) == nil)      // the workspace makes it when it is opened (`ensureScratchpad`)
                    HeaderIconButton(title: "New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder() }      // named in a question, as the phone does
                }
            }
            .padding(.leading, 20).padding(.trailing, 14)   // the title lines up with the traffic lights above it
            .padding(.top, WindowLayout.sidebarHeaderTop).padding(.bottom, 10)
            // Home, the planner, the Feed and the inbox stay where they are while the folders roll under the line below them. A list of its own, so that their rows are the sidebar's own (the same
            // selection, the same size) and are chosen like the rows below. Not dragged, and nothing is dropped on them.
            List(selection: topSelection(sections)) {
                Label { Text("Home").sidebarRowFont() } icon: { SidebarIcon(systemImage: "house") }.tag(Top.home)
                if let planner = sections.plannerRow { FolderItem(folder: planner.folder, systemImage: planner.symbol, isPinned: true) { Top.place(.folder($0)) } }
                Label { Text(RightSidebarTab.feed.title).sidebarRowFont() } icon: { SidebarIcon(systemImage: RightSidebarTab.feed.symbol) }.tag(Top.feed)
                if let inbox = sections.inboxRow { FolderItem(folder: inbox.folder, systemImage: inbox.symbol, isPinned: true) { Top.place(.folder($0)) } }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .background(SidebarSelectionTint(accent: typography.accent))
            .frame(height: Self.topRoom + Self.topRowHeight * CGFloat(2 + topPlaces(sections).count))
            Rectangle().fill(Color(Palette.hairline)).frame(height: 1)      // as the panel's lines are
            List(selection: foldersSelection(sections)) {
                if let children = sections.inbox?.children {      // the folders in the inbox's folder, which its row does not open out
                    Section { FolderRows(folders: children, parent: store.state.inbox.folder, tag: SidebarItem.folder) }
                }
                // The folders at the top of the workspace: one that only holds folders is a heading over them, in its saved place among the rows of the others.
                ForEach(sections.others) { folder in
                    if folder.isGroup { FolderGroup(folder: folder) } else { FolderItem(folder: folder, tag: SidebarItem.folder) }
                }

                if !store.index.tags.isEmpty {
                    Section(isExpanded: $tagsExpanded) {      // a heading that opens and closes, as a group's is
                        ForEach(store.index.tags) { tag in
                            HStack {
                                Label { Text(tag.name).sidebarRowFont() } icon: { SidebarIcon(systemImage: "number") }
                                Spacer(minLength: 0)
                                RowCount(count: tag.count)
                            }
                            .tag(SidebarItem.tag(tag.name))
                        }
                    } header: {
                        Text("Tags").sidebarHeadingStyle()
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)         // the window's own surface shows through
            .background(SidebarDropGuard())
            .background(SidebarSelectionTint(accent: typography.accent))
            .background(RowDoubleClick {      // the first click of it selected the row: a folder's name can be edited
                if case .folder(let path)? = store.sidebarSelection { store.beginRenameFolder(path) }
            })
        }
        .confirmingDeletion(of: $store.folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { store.trashFolder($0) }
    }
}

/// A folder at the top of the workspace that only holds folders: a heading with a chevron, the system's section header of a sidebar, that opens and closes over the folders in it
/// (which the workspace remembers, as it does for a folder's row). It is not a place to choose, so no note is made in it from the sidebar; a folder is, from its heading's menu.
private struct FolderGroup: View {
    @Environment(WorkspaceStore.self) private var store
    let folder: FolderNode

    var body: some View {
        Section(isExpanded: Binding(get: { store.isFolderExpanded(folder.id) }, set: { store.setFolderExpanded(folder.id, $0) })) {
            FolderRows(folders: folder.children ?? [], parent: folder.id, tag: SidebarItem.folder)
        } header: {
            Text(folder.name).sidebarHeadingStyle()
                .contextMenu { Button("New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder(in: folder.id) } }
        }
    }
}

private extension View {
    /// The colour of a sidebar section's heading (a group's, Tags): the secondary text colour, a shade darker than the faint one the system gives a heading in a sidebar; and its face, the
    /// theme's text typeface at the system's heading size (see `sidebarRowFont`).
    func sidebarHeadingStyle() -> some View { foregroundStyle(.secondary).themedFont(.subheadline, weight: .semibold) }

    /// A sidebar row's text, in the theme's text typeface at the system's own size. A list in the sidebar style sets the font of its rows itself, which neither the window's font nor the
    /// list's reaches, so each row's text names it; this is the one place that does.
    func sidebarRowFont() -> some View { themedFont(.body).modifier(SidebarRowInk()) }
}

/// A sidebar row's text colour: the window's text style (the theme's ink) on a row that is not chosen, and white on the chosen one's accent. The system sets a chosen row's text itself, but not
/// over a text style the window names (`accented(by:)`), so the row says it, as its icon (`SidebarIcon`) and its count (`CountBadge`) do.
private struct SidebarRowInk: ViewModifier {
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View {
        content.foregroundStyle(prominence == .increased ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
    }
}

/// A folder being dragged: its path in the workspace.
private struct FolderDrag: Codable, Transferable {
    let path: String
    /// JSON, a system type, so the drop needs no type declared in the app's Info.plist; anything that does not decode as a
    /// folder path is ignored.
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}

private extension WorkspaceStore {
    /// Dropped on a folder: moved into it.
    func drop(_ drags: [FolderDrag], into parent: String) -> Bool {
        guard let drag = drags.first else { return false }
        return moveFolder(drag.path, into: parent)
    }
}

/// One level of the folder tree. Folders can be dragged into a different order within their level, into another folder
/// (drop on it), or out to another level (drop between its folders). The order is
/// saved with the workspace; moving into another folder moves it on disk, with links updated.
private struct FolderRows<Tag: Hashable>: View {
    @Environment(WorkspaceStore.self) private var store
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
    /// The row is kept at the top (`PinnedFolder`): it is not dragged.
    var isPinned = false
    /// What the row selects in its list, given the folder's path.
    let tag: (String) -> Tag
    @State private var isTargeted = false
    @Environment(WorkspaceStore.self) private var store

    /// The planner's row while a folder inside it is open: it is not selected, as its folders are not in the sidebar, but it is where the open folder is.
    private var isOnTrail: Bool { store.isInsidePlanner && store.state.isPlanner(.folder(folder.id)) }

    var body: some View {
        if folder.children != nil {
            DisclosureGroup(isExpanded: Binding(get: { store.isFolderExpanded(folder.id) }, set: { store.setFolderExpanded(folder.id, $0) })) { FolderRows(folders: folder.children ?? [], parent: folder.id, tag: tag) } label: { FolderRow(folder: folder, systemImage: systemImage, isPinned: isPinned, isTargeted: $isTargeted).tag(tag(folder.id)) }
                .rowBackground(isTargeted: isTargeted, isOnTrail: isOnTrail)
        } else {
            FolderRow(folder: folder, systemImage: systemImage, isPinned: isPinned, isTargeted: $isTargeted).tag(tag(folder.id))
                .rowBackground(isTargeted: isTargeted, isOnTrail: isOnTrail)
        }
    }
}

private extension View {
    /// A folder row's own background, drawn by the list, in place of none: under a dragged folder, or, on the trail to the open folder, the grey of a selection that is not the list's own.
    @ViewBuilder func rowBackground(isTargeted: Bool, isOnTrail: Bool) -> some View {
        if isTargeted { listRowBackground(DropHighlight()) }
        else if isOnTrail { listRowBackground(TrailHighlight()) }
        else { listRowBackground(nil as Color?) }
    }
}

/// The sidebar's selection highlight is inset this far from the edges.
private let highlightInset: CGFloat = 10

private struct DropHighlight: View {
    @Environment(\.accentTint) private var accentTint

    var body: some View {
        RoundedRectangle(radius: Radius.row)
            .fill(accentTint.opacity(0.25))
            .overlay(RoundedRectangle(radius: Radius.row).strokeBorder(accentTint.opacity(0.9), lineWidth: 1.5))
            .padding(.horizontal, highlightInset)
    }
}

/// A row that is not chosen but has what is chosen inside it: the selection's shape, in the grey the notes list gives its selection while the note's text has the keyboard.
private struct TrailHighlight: View {
    var body: some View {
        RoundedRectangle(radius: Radius.row)
            .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
            .padding(.horizontal, highlightInset)
    }
}

private struct FolderRow: View {
    @Environment(WorkspaceStore.self) private var store
    let folder: FolderNode
    let systemImage: String
    let isPinned: Bool
    @Binding var isTargeted: Bool
    /// What is typed in the field while the name is edited.
    @State private var name = ""
    @FocusState private var isTyping: Bool

    private var isRenaming: Bool { store.renamingFolder == folder.id }
    /// The inbox's count is a badge, in place of the plain number the other rows have.
    private var isInbox: Bool { store.state.inbox.place == .folder(folder.id) }
    /// The planner's row has no count: what its own notes number (a plan or two, the days being in its years' folders) says little.
    private var isPlanner: Bool { store.state.isPlanner(.folder(folder.id)) }

    var body: some View {
        let isMoving = store.pendingFolderMove.map { !$0.isRename && $0.newPath == folder.id } ?? false      // a rename shows at once, as it will be
        label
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
                Label { Text(folder.name).sidebarRowFont() } icon: { SidebarIcon(systemImage: systemImage) }
                Spacer(minLength: 0)
                if isInbox {
                    CountBadge(count: folder.ownCount).padding(.trailing, RowCount.trailingInset)      // it ends where the other rows' numbers do
                } else if !isPlanner {
                    RowCount(count: folder.ownCount)      // what its list shows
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
                .sidebarRowFont()
                .focused(isFocused)
                .onSubmit(submit)
                .onExitCommand(perform: cancel)
        } icon: { SidebarIcon(systemImage: systemImage) }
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
