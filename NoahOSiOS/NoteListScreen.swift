import SwiftUI

/// The notes of the place the sidebar shows, in its sort order with the pinned notes first; or, while there is a search, what it finds.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault
    @State private var isNamingFolder = false
    @State private var folderName = ""
    @State private var noteToDelete: NoteRecord?
    /// The headings rolled up, which stay so the next time: the place and the heading's name, a line each.
    @AppStorage("collapsedNoteGroups") private var collapsedRaw = ""
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var vault = vault
        List(selection: $vault.noteSelection) {
            if vault.isSearching {
                Section {
                    ForEach(vault.searchResults) { note in
                        NoteRow(note: note, detail: vault.snippets[note.id] ?? note.folder, requestDelete: { noteToDelete = note }).tag(note.id)
                            .listRowBackground(rowFill(note))
                    }
                }
            } else {
                ForEach(vault.noteGroups) { group in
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
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemBackground))      // the notes' own, as Tasks has it, and the notes are the cards on it
        .navigationTitle(title)
        .refreshable { vault.rescan() }
        .confirmingNoteDeletion(of: $noteToDelete) { vault.delete($0.id) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Sort By", systemImage: "arrow.up.arrow.down") { NoteSortPickers(sort: Binding(get: { vault.sort }, set: { vault.setSort($0) })) }
                    .disabled(vault.isSearching)       // what a search finds is in the order of the match
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("New", systemImage: "plus") {
                    Button("New Note", systemImage: "square.and.pencil") { vault.newNote() }
                    Button("New Folder…", systemImage: "folder.badge.plus") { folderName = ""; isNamingFolder = true }
                }
            }
        }
        .alert("New Folder", isPresented: $isNamingFolder) {
            TextField("Name", text: $folderName)
            Button("Create") { vault.newFolder(named: folderName, inFolder: vault.currentFolder) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vault.currentFolder.isEmpty ? "In the vault." : "In “\(FolderPath.name(of: vault.currentFolder))”.")
        }
        .overlay {
            if vault.isSearching && vault.searchResults.isEmpty { ContentUnavailableView.search(text: vault.searchText) }
            else if !vault.isSearching && vault.noteGroups.isEmpty && !vault.isScanning { ContentUnavailableView("No notes", systemImage: "doc.text") }
        }
    }

    private func rows(of group: NoteGroup) -> some View {
        ForEach(group.notes) { note in
            NoteRow(note: note, detail: vault.sort.date(of: note).formatted(date: .abbreviated, time: .shortened), requestDelete: { noteToDelete = note }).tag(note.id)
                .listRowBackground(rowFill(note))
        }
    }

    /// A note's card. Where the note list and the note are side by side (an iPad) the open one is marked, as a list marks its selection;
    /// on a phone the note has the whole screen, and what was opened last is not marked on the way back.
    private func rowFill(_ note: NoteRecord) -> Color {
        sizeClass == .regular && vault.noteSelection == note.id ? Color(uiColor: .systemFill) : PhoneCards.fill
    }

    private func key(_ group: NoteGroup) -> String { "\(vault.sidebarSelection.map { String(describing: $0) } ?? "")\n\(group.title)" }
    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: "\u{1F}").map(String.init)) }
    private func isCollapsed(_ group: NoteGroup) -> Bool { collapsed.contains(key(group)) }

    private func toggle(_ group: NoteGroup) {
        var keys = collapsed
        if keys.remove(key(group)) == nil { keys.insert(key(group)) }
        withAnimation { collapsedRaw = keys.sorted().joined(separator: "\u{1F}") }
    }

    private var title: String {
        switch vault.sidebarSelection {
        case .allNotes, nil: "All Notes"
        case .folder(let path): FolderPath.name(of: path)
        case .tag(let tag): "#" + tag
        }
    }
}

private struct NoteRow: View {
    @Environment(PhoneVault.self) private var vault
    let note: NoteRecord
    let detail: String
    let requestDelete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(note.title).font(.headline).lineLimit(1)
                    if note.hasConflictingVersions { ConflictingVersionsBadge() }
                    if note.contentSkipped { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let root = vault.url, let picture = vault.index.thumbnailAttachment(for: note.id) {
                NoteThumbnail(url: root.appendingPathComponent(picture))
            }
        }
        .noteRowSwipeActions(isPinned: vault.isPinned(note.id), togglePin: { vault.togglePin(note.id) }, requestDelete: requestDelete)
    }
}
