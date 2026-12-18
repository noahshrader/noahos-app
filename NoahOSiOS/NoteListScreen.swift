import SwiftUI

/// The notes of the place the sidebar shows, in its sort order with the pinned notes first; or, while there is a search, what it finds.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        List(selection: $vault.noteSelection) {
            if vault.isSearching {
                ForEach(vault.searchResults) { note in
                    NoteRow(note: note, detail: vault.snippets[note.id] ?? note.folder).tag(note.id)
                }
            } else {
                ForEach(vault.noteGroups) { group in
                    Section(group.title) {
                        ForEach(group.notes) { note in
                            NoteRow(note: note, detail: note.modified.formatted(date: .abbreviated, time: .shortened)).tag(note.id)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .searchable(text: $vault.searchText, prompt: "Search all notes")
        .refreshable { vault.rescan() }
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

private struct NoteRow: View {
    @Environment(PhoneVault.self) private var vault
    let note: NoteRecord
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(note.title).font(.headline).lineLimit(1)
                    if note.contentSkipped { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let root = vault.url, let picture = vault.index.thumbnailAttachment(for: note.id) {
                NoteThumbnail(url: root.appendingPathComponent(picture))
            }
        }
    }
}
