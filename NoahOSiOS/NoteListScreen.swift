import SwiftUI

/// The notes of a place (the one the Notes tab's sidebar shows, or a folder opened from its list), in its sort order with the pinned notes first.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault
    let place: SidebarItem?
    /// The place's notes in their groups (`PhoneVault.noteGroups`, `groups(for:)`).
    let groups: [NoteGroup]
    /// The folders in the place, listed under its notes (`ChildFolderSection`) unless the person has hidden them in it, and what opens one; none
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
        // Choosing a row opens its note (`selection`, which the split view shows), and leaves no row chosen, as in Search: a chosen row hides the rules above and
        // below it, and the note's row stayed chosen while coming back from it, until the split view let go of the note, when the rules came back with a jump.
        // Nothing can be chosen but a note's row (`rows(of:)` says so): every other row, the folders now, and any added later, is not, by the
        // one `selectionDisabled` over all of them. A tap on a row that could be chosen would take the phone to the note screen with no note open.
        List(selection: .opening { selection = $0 }) {
            Group {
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
                if showsFolders { foldersSection }      // every folder's list has its folders after its notes
            }
            .selectionDisabled()
        }
        .listStyle(.plain)
        .contentMargins(.bottom, PhoneLayout.sectionGap, for: .scrollContent)      // the last row does not butt up against the tab bar
        .listSectionSpacing(.custom(HeadingRowRoom.afterSection))      // the room above a heading that every list and page of the phone leaves (`PhoneLayout.sectionGap`)
        .navigationTitle((place ?? .allNotes).title)
        .refreshable { vault.reload() }
        .confirmingDeletion(of: $noteToDelete, kind: .note, named: \.title) { vault.trash($0.id) }
        .toolbar {
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {      // the same choices, in the same order, as the Mac's list header (the New menu is beside it)
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                        NoteSortPickers(sort: Binding(get: { vault.sort(for: place) }, set: { vault.setSort($0, for: place) }))
                    }
                    if !childFolders.isEmpty {
                        Button(ChildFolders.toggleTitle(hidden: isHidingFolders), systemImage: ChildFolders.toggleSymbol(hidden: isHidingFolders)) { vault.hiddenChildFolders.toggle(key: foldersKey) }
                    }
                }
            }
            if isPlannerFolder {      // between More and New, as the Mac's list header has it
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Timeline", systemImage: TimelinePage.symbol) { showsTimeline = true }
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
        .opensDebugPlannerViews(inPlanner: isPlannerFolder, timeline: $showsTimeline) { vault.newNote(inFolder: folder) }
        #endif
        .newFolderAlert(in: $newFolderParent)
        .renameFolderAlert(of: $folderToRename)
        .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { vault.trashFolder($0) }
        .overlay {
            if groups.isEmpty && !showsFolders && !vault.isIndexing { NoNotesView() }
        }
    }

    private var foldersSection: some View {
        ChildFolderSection(childFolders: childFolders, open: openFolder, isCollapsed: isCollapsed(key: foldersKey), toggle: { toggle(key: foldersKey) }, newFolderParent: $newFolderParent, folderToRename: $folderToRename, folderToDelete: $folderToDelete)
    }

    /// The group's notes as rows.
    private func rows(of group: NoteGroup) -> some View {
        let notes = group.notes
        let isCard = group.isPinnedSection      // the pinned notes are one card, as Apple Notes draws its groups
        return ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
            PhoneNoteRow(model: vault.rowModel(of: note, detail: vault.sort(for: place).date(of: note).formatted(Date.FormatStyle.noteDay)),
                         requestDelete: { noteToDelete = note }).equatable().tag(note.id)
                .selectionDisabled(false)      // the only rows that may be chosen
                .cardRow(index, of: notes.count, when: isCard)
                .endsSection(index == notes.count - 1)
        }
    }

    private func key(_ group: NoteGroup) -> String { CollapsedSections.key(place: place, heading: group.title) }
    /// The notes' groups, with a heading for the notes where the folders under them have a heading too.
    private var shownGroups: [NoteGroup] { showsFolders ? groups.underSections() : groups }
    private var showsFolders: Bool { !childFolders.isEmpty && !isHidingFolders }
    /// Whether the list is the planner folder's, which has the Timeline of its pictures.
    private var isPlannerFolder: Bool { vault.state.isPlanner(place) }

    private var foldersKey: String { ChildFolders.key(in: place) }
    private var isHidingFolders: Bool { vault.hiddenChildFolders.isCollapsed(key: foldersKey) }
    private func isCollapsed(_ group: NoteGroup) -> Bool { isCollapsed(key: key(group)) }
    private func toggle(_ group: NoteGroup) { toggle(key: key(group)) }
    private func isCollapsed(key: String) -> Bool { vault.collapsedHeadings.isCollapsed(key: key) }
    private func toggle(key: String) { withAnimation { vault.collapsedHeadings.toggle(key: key) } }

    /// Where a note or folder made from the list goes.
    private var folder: String { place?.folderPath ?? "" }
}

/// Everything a row shows, as values (see `PhoneVault.rowModel`).
struct PhoneNoteRowModel: Equatable {
    let content: NoteRowContent
    /// Under the title: the date the list is sorted by, or the snippet of a search.
    let detail: String
    let isPinned: Bool
}

struct PhoneNoteRow: View, Equatable {
    @Environment(PhoneVault.self) private var vault
    let model: PhoneNoteRowModel
    let requestDelete: () -> Void
    private var note: NoteRecord { model.content.note }
    private var detail: String { model.detail }

    /// A row is the same when what it shows is: what a tap does is the same too (`requestDelete` names the same note).
    static func == (a: PhoneNoteRow, b: PhoneNoteRow) -> Bool { a.model == b.model }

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
            if let thumbnail = model.content.thumbnail { NoteThumbnail(url: thumbnail) }
        }
        .noteRowSwipeActions(isPinned: model.isPinned, togglePin: { vault.togglePin(note.id) }, requestDelete: requestDelete)
        .contextMenu {
            NoteMenuItems(canEdit: !note.contentSkipped, propertiesChange: vault.propertiesChange(for: note.id),
                          destinations: vault.folderTree.destinations(forMovingNoteIn: note.folder, inbox: vault.state.inbox), move: { vault.moveNote(note.id, into: $0) },
                          cleanUp: { vault.cleanUpFormatting(note.id) }, changeProperties: { vault.changeProperties(of: note.id, $0) })
            Divider()
            DeleteButton(action: requestDelete)
        }
    }
}
