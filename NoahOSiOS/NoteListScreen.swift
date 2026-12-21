import SwiftUI

/// The notes of a place (the one the Notes tab's sidebar shows, or a folder of a tab of one folder's own), in its sort order with the pinned notes first.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault
    let place: SidebarItem?
    /// The place's notes in their groups (`PhoneVault.noteGroups`, `groups(for:)`).
    let groups: [NoteGroup]
    /// The folders in the place, listed above its notes (`ChildFolderSection`) unless the person has hidden them in it, and what opens one; none
    /// where the sidebar lists them (a tag, All Notes).
    var childFolders: [FolderNode] = []
    var openFolder: (_ folder: String) -> Void = { _ in }
    /// The note open from the list.
    @Binding var selection: String?
    /// The folder a new folder is being named in.
    @State private var newFolderParent: String?
    @State private var folderToRename: String?
    @State private var folderToDelete: String?
    @State private var noteToDelete: NoteRecord?
    @State private var showsTimeline = false

    var body: some View {
        List(selection: $selection) {
            if let dailyNote {
                Section {
                    rows(of: NoteGroup(title: "", notes: [dailyNote]))
                } header: {
                    FoldableHeader(name: DailyNote.listHeading, isCollapsed: false, canFold: false, tap: {}, fold: {}) {
                        Text(DailyNote.listHeading).font(.sidebarHeading).foregroundStyle(Color.primary)
                    }
                }
            }
            if showsFolders {
                ChildFolderSection(childFolders: childFolders, open: openFolder, isCollapsed: isCollapsed(key: foldersKey), toggle: { toggle(key: foldersKey) }, newFolderParent: $newFolderParent, folderToRename: $folderToRename, folderToDelete: $folderToDelete)
            }
            ForEach(shownGroups) { group in
                if group.title.isEmpty {      // a list with no sections
                    Section { rows(of: group) }
                } else {
                    Section {
                        if !isCollapsed(group) { rows(of: group) }
                    } header: {
                        FoldableHeader(name: group.title, isCollapsed: isCollapsed(group), tap: { toggle(group) }, fold: { toggle(group) }) {
                            Text(group.title).font(.sidebarHeading).foregroundStyle(Color.primary)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .refreshable { vault.rescan() }
        .confirmingDeletion(of: $noteToDelete, kind: .note, named: \.title) { vault.delete($0.id) }
        .toolbar {
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {      // the same choices, in the same order, as the Mac's list header
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                        NoteSortPickers(sort: Binding(get: { vault.sort(for: place) }, set: { vault.setSort($0, for: place) }))
                    }
                    if !childFolders.isEmpty {
                        Button(ChildFolders.toggleTitle(hidden: isHidingFolders), systemImage: ChildFolders.toggleSymbol(hidden: isHidingFolders)) { vault.hiddenChildFolders.toggle(key: foldersKey) }
                    }
                }
            }
            if isPlannerFolder {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Timeline", systemImage: TimelinePage.symbol) { showsTimeline = true }      // between the menu and New
                }
            }
            if vault.state.inbox.allowsAdding(to: folder) {      // nothing is added in the inbox
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("New", systemImage: "plus") {
                        Button("New Note", systemImage: "square.and.pencil") { vault.newNote(inFolder: folder) }
                        Button("New Folder…", systemImage: "folder.badge.plus") { newFolderParent = folder }
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showsTimeline) {
            TimelineScreen { id in
                showsTimeline = false
                vault.open(noteID: id)
            }
        }
        #if DEBUG
        .task { if CommandLine.arguments.contains("-devTimeline") && isPlannerFolder { showsTimeline = true } }      // Debug builds: opens the Timeline, for a screenshot
        #endif
        .newFolderAlert(in: $newFolderParent)
        .renameFolderAlert(of: $folderToRename)
        .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { vault.deleteFolder($0) }
        .overlay {
            if groups.isEmpty && !hasSectionAbove && !vault.isScanning { ContentUnavailableView("No notes", systemImage: "doc.text") }
        }
    }

    private func rows(of group: NoteGroup) -> some View {
        ForEach(group.notes) { note in
            NoteRow(note: note, detail: vault.sort(for: place).date(of: note).formatted(date: .abbreviated, time: .shortened), requestDelete: { noteToDelete = note }).tag(note.id)
        }
    }

    private func key(_ group: NoteGroup) -> String { CollapsedSections.key(place: place, heading: group.title) }
    /// The notes' groups, with a heading for the notes where a section above them has one.
    private var shownGroups: [NoteGroup] { hasSectionAbove ? groups.underSections() : groups }
    private var showsFolders: Bool { !childFolders.isEmpty && !isHidingFolders }
    /// The day's note, above the folders, in the planner folder's list.
    private var dailyNote: NoteRecord? { vault.state.dailyNoteListed(in: place, of: vault.index) }
    private var hasSectionAbove: Bool { dailyNote != nil || showsFolders }
    /// Whether the list is the planner folder's, which has the Timeline of its pictures.
    private var isPlannerFolder: Bool { vault.state.plannerFolder.map { place == .folder($0) } ?? false }

    private var foldersKey: String { ChildFolders.key(in: place) }
    private var isHidingFolders: Bool { vault.hiddenChildFolders.isCollapsed(key: foldersKey) }
    private func isCollapsed(_ group: NoteGroup) -> Bool { isCollapsed(key: key(group)) }
    private func toggle(_ group: NoteGroup) { toggle(key: key(group)) }
    private func isCollapsed(key: String) -> Bool { vault.collapsedHeadings.isCollapsed(key: key) }
    private func toggle(key: String) { withAnimation { vault.collapsedHeadings.toggle(key: key) } }

    /// Where a note or folder made from the list goes.
    private var folder: String { place?.folderPath ?? "" }

    private var title: String {
        switch place {
        case .allNotes, nil: "All Notes"
        case .folder(let path): FolderPath.name(of: path)
        case .tag(let tag): "#" + tag
        }
    }
}

struct NoteRow: View {
    @Environment(PhoneVault.self) private var vault
    let note: NoteRecord
    let detail: String
    let requestDelete: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading) {
                HStack {
                    Text(note.title).font(.headline).lineLimit(1)
                    if note.hasConflictingVersions { ConflictingVersionsBadge() }
                    if note.contentSkipped { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let root = vault.url, let picture = vault.index.thumbnailAttachment(for: note.id) {
                NoteThumbnail(url: root.appendingPathComponent(picture))
            }
        }
        .noteRowSwipeActions(isPinned: vault.isPinned(note.id), togglePin: { vault.togglePin(note.id) }, requestDelete: requestDelete)
        .contextMenu {
            NoteMenuItems(canEdit: !note.contentSkipped, propertiesChange: vault.propertiesChange(for: note.id),
                          destinations: vault.folderTree.destinations(forMovingNoteIn: note.folder, inbox: vault.state.inbox), move: { vault.moveNote(note.id, into: $0) },
                          cleanUp: { vault.cleanUpFormatting(note.id) }, changeProperties: { vault.changeProperties(of: note.id, $0) })
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: requestDelete)
        }
    }
}
