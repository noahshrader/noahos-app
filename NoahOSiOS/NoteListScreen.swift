import SwiftUI

/// The notes of the place the sidebar shows, in its sort order with the pinned notes first.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault
    /// The folder a new folder is being named in.
    @State private var newFolderParent: String?
    @State private var noteToDelete: NoteRecord?
    /// The headings rolled up, which stay so the next time (`CollapsedSections`).
    @State private var collapsed = CollapsedSections.load(.notes)

    var body: some View {
        @Bindable var vault = vault
        List(selection: $vault.noteSelection) {
            ForEach(vault.noteGroups) { group in
                if group.title.isEmpty {      // a list with no sections
                    Section { rows(of: group) }
                } else {
                    Section {
                        if !isCollapsed(group) { rows(of: group) }
                    } header: {
                        FoldableHeader(name: group.title, isCollapsed: isCollapsed(group), setting: .plainList, tap: { toggle(group) }, fold: { toggle(group) }) {
                            Text(group.title).font(.sidebarHeading).foregroundStyle(Color.primary)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .refreshable { vault.rescan() }
        .onChange(of: collapsed) { collapsed.save() }
        .confirmingNoteDeletion(of: $noteToDelete) { vault.delete($0.id) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Sort By", systemImage: "ellipsis") { NoteSortPickers(sort: Binding(get: { vault.sort }, set: { vault.setSort($0) })) }
            }
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {
                Menu("New", systemImage: "plus") {
                    Button("New Note", systemImage: "square.and.pencil") { vault.newNote() }
                    Button("New Folder…", systemImage: "folder.badge.plus") { newFolderParent = vault.currentFolder }
                }
            }
        }
        .newFolderAlert(in: $newFolderParent)
        .overlay {
            if vault.noteGroups.isEmpty && !vault.isScanning { ContentUnavailableView("No notes", systemImage: "doc.text") }
        }
    }

    private func rows(of group: NoteGroup) -> some View {
        ForEach(group.notes) { note in
            NoteRow(note: note, detail: vault.sort.date(of: note).formatted(date: .abbreviated, time: .shortened), requestDelete: { noteToDelete = note }).tag(note.id)
        }
    }

    private func key(_ group: NoteGroup) -> String { CollapsedSections.key(place: vault.sidebarSelection, heading: group.title) }
    private func isCollapsed(_ group: NoteGroup) -> Bool { collapsed.isCollapsed(key: key(group)) }
    private func toggle(_ group: NoteGroup) { withAnimation { collapsed.toggle(key: key(group)) } }

    private var title: String {
        switch vault.sidebarSelection {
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
                          destinations: vault.folderTree.destinations(forMovingNoteIn: note.folder), move: { vault.moveNote(note.id, into: $0) },
                          cleanUp: { vault.cleanUpFormatting(note.id) }, changeProperties: { vault.changeProperties(of: note.id, $0) })
        }
    }
}
