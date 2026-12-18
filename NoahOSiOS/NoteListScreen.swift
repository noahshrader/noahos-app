import SwiftUI

/// The notes of the place the sidebar shows, in its sort order with the pinned notes first; or, while there is a search, what it finds.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @State private var isNamingFolder = false
    @State private var folderName = ""
    @State private var noteToDelete: NoteRecord?

    var body: some View {
        @Bindable var navigation = navigation
        @Bindable var vault = vault
        List(selection: $vault.noteSelection) {
            if vault.isSearching {
                ForEach(vault.searchResults) { note in
                    NoteRow(note: note, detail: vault.snippets[note.id] ?? note.folder, requestDelete: { noteToDelete = note }).tag(note.id)
                }
            } else {
                ForEach(vault.noteGroups) { group in
                    Section(group.title) {
                        ForEach(group.notes) { note in
                            NoteRow(note: note, detail: vault.sort.date(of: note).formatted(date: .abbreviated, time: .shortened), requestDelete: { noteToDelete = note }).tag(note.id)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .modifier(ShownSearch(text: $vault.searchText, isShown: $navigation.searchShown))
        .onChange(of: navigation.searchShown) { _, shown in if !shown { vault.searchText = "" } }   // closing the field clears what was typed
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

    private var title: String {
        switch vault.sidebarSelection {
        case .allNotes, nil: "All Notes"
        case .folder(let path): FolderPath.name(of: path)
        case .tag(let tag): "#" + tag
        }
    }
}

/// The search field, there only while the search icon in the bar has asked for it (with the keyboard up); its own close button
/// puts it away. Searching everything, wherever the list is.
private struct ShownSearch: ViewModifier {
    @Binding var text: String
    @Binding var isShown: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if isShown {
            content.searchable(text: $text, isPresented: $isShown, prompt: "Search all notes")
        } else {
            content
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
