import SwiftUI

/// The notes of a place (the one the Notes tab's sidebar shows, or a folder of a tab of one folder's own), in its sort order with the pinned notes first.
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
    /// The part of Progress shown in a sheet (`PlannerProgressCards`).
    @State private var progressPart: GoalsPage.Part?

    var body: some View {
        // Choosing a row opens its note (`selection`, which the split view shows), and leaves no row chosen, as in Search: a chosen row hides the rules above and
        // below it, and the note's row stayed chosen while coming back from it, until the split view let go of the note, when the rules came back with a jump.
        // Nothing can be chosen but a note's row (`rows(of:)` says so): every other row, the progress cards and the folders now, and any added later, is not, by the
        // one `selectionDisabled` over all of them. A tap on a row that could be chosen would take the phone to the note screen with no note open.
        List(selection: .opening { selection = $0 }) {
            Group {
                if listsProgress {
                    Section {
                        PlannerProgressCards(content: vault.goalsContent, open: { progressPart = $0 })
                            .listRowInsets(EdgeInsets(top: 8, leading: SectionCard.inset, bottom: 8, trailing: SectionCard.inset))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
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
                    if isPlannerFolder {
                        Button("Timeline", systemImage: TimelinePage.symbol) { showsTimeline = true }
                        Divider()
                    }
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                        NoteSortPickers(sort: Binding(get: { vault.sort(for: place) }, set: { vault.setSort($0, for: place) }))
                    }
                    if !childFolders.isEmpty {
                        Button(ChildFolders.toggleTitle(hidden: isHidingFolders), systemImage: ChildFolders.toggleSymbol(hidden: isHidingFolders)) { vault.hiddenChildFolders.toggle(key: foldersKey) }
                    }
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
        .sheet(item: $progressPart) { PlannerProgressScreen(part: $0) }
        .navigationDestination(isPresented: $showsTimeline) {
            TimelineScreen { id in
                showsTimeline = false
                vault.open(noteID: id)
            }
        }
        #if DEBUG
        .task {      // Debug builds: opens the Timeline, This Week's Focus, Progress or a new note, for a screenshot
            if CommandLine.arguments.contains("-devTimeline") && isPlannerFolder { showsTimeline = true }
            if CommandLine.arguments.contains("-devFocus") && isPlannerFolder { progressPart = .focus }
            if CommandLine.arguments.contains("-devProgress") && isPlannerFolder { progressPart = .rest }
            if CommandLine.arguments.contains("-devNewNote") { vault.newNote(inFolder: folder) }      // the note a New Note makes, for a screenshot
        }
        #endif
        .newFolderAlert(in: $newFolderParent)
        .renameFolderAlert(of: $folderToRename)
        .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { vault.trashFolder($0) }
        .overlay {
            if groups.isEmpty && !listsProgress && !showsFolders && !vault.isIndexing { ContentUnavailableView("No notes", systemImage: "doc.text") }
        }
    }

    private var foldersSection: some View {
        ChildFolderSection(childFolders: childFolders, open: openFolder, isCollapsed: isCollapsed(key: foldersKey), toggle: { toggle(key: foldersKey) }, newFolderParent: $newFolderParent, folderToRename: $folderToRename, folderToDelete: $folderToDelete)
    }

    /// The group's notes as rows. Its Progress row is not one here: Progress is the cards above the list (`PlannerProgressCards`).
    private func rows(of group: NoteGroup) -> some View {
        let notes = group.entries.compactMap { entry -> (note: NoteRecord, symbol: String?)? in
            if case .note(let note, let symbol) = entry { (note, symbol) } else { nil }
        }
        let isCard = group.isPlannerSection || group.isPinnedSection      // the year's section and the pinned notes are each one card, as Apple Notes draws its groups
        return ForEach(Array(notes.enumerated()), id: \.element.note.id) { index, entry in
            NoteRow(model: vault.rowModel(of: entry.note, detail: vault.sort(for: place).date(of: entry.note).formatted(Date.FormatStyle.noteDay), symbol: entry.symbol,
                                          canPin: !group.isPlannerSection),
                    requestDelete: { noteToDelete = entry.note }).equatable().tag(entry.note.id)
                .selectionDisabled(false)      // the only rows that may be chosen
                .cardRow(index, of: notes.count, when: isCard)
                .endsSection(index == notes.count - 1)
        }
    }

    private func key(_ group: NoteGroup) -> String { CollapsedSections.key(place: place, heading: group.title) }
    /// The notes' groups, with a heading for the notes where the folders under them have a heading too.
    private var shownGroups: [NoteGroup] { showsFolders ? groups.underSections() : groups }
    private var showsFolders: Bool { !childFolders.isEmpty && !isHidingFolders }
    /// Whether the list has Progress, as the cards above it (the planner folder's list).
    private var listsProgress: Bool { vault.state.listsProgress(in: place) }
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
struct NoteRowModel: Equatable {
    let note: NoteRecord
    /// Under the title: the date the list is sorted by, or the snippet of a search.
    let detail: String
    let isPinned: Bool
    /// Whether the row can be pinned or unpinned: not the planner's own notes.
    let canPin: Bool
    /// The picture of the note's thumbnail, if it has one.
    let thumbnail: URL?
    /// The icon before the row, for the planner's own notes (`NoteGroup.symbols`).
    var symbol: String?
}

struct NoteRow: View, Equatable {
    @Environment(PhoneVault.self) private var vault
    let model: NoteRowModel
    let requestDelete: () -> Void
    private var note: NoteRecord { model.note }
    private var detail: String { model.detail }

    /// A row is the same when what it shows is: what a tap does is the same too (`requestDelete` names the same note).
    static func == (a: NoteRow, b: NoteRow) -> Bool { a.model == b.model }

    var body: some View {
        HStack(alignment: .center, spacing: PlannerIcon.spacing) {
            if let symbol = model.symbol { PlannerIcon(symbol: symbol, color: .accentColor) }
            VStack(alignment: .leading) {
                HStack {
                    Text(note.title).font(.headline).lineLimit(1)
                    if note.hasConflictingVersions { ConflictingVersionsBadge() }
                    if note.contentSkipped { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let thumbnail = model.thumbnail { NoteThumbnail(url: thumbnail) }
        }
        .noteRowSwipeActions(canPin: model.canPin, isPinned: model.isPinned, togglePin: { vault.togglePin(note.id) }, requestDelete: requestDelete)
        .contextMenu {
            NoteMenuItems(canEdit: !note.contentSkipped, propertiesChange: vault.propertiesChange(for: note.id),
                          destinations: vault.folderTree.destinations(forMovingNoteIn: note.folder, inbox: vault.state.inbox), move: { vault.moveNote(note.id, into: $0) },
                          cleanUp: { vault.cleanUpFormatting(note.id) }, changeProperties: { vault.changeProperties(of: note.id, $0) })
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: requestDelete)
        }
    }
}
