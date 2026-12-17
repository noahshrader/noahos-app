import SwiftUI

struct NoteListView: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let groups = store.noteGroups
        let noteCount = groups.reduce(0) { $0 + $1.notes.count }
        List(selection: $store.noteSelection) {
            ForEach(groups) { group in
                if group.title.isEmpty {
                    rows(group.notes)
                } else {
                    Section(group.title) { rows(group.notes) }
                }
            }
        }
        .onDeleteCommand { if let id = store.noteSelection { store.trash(id) } }
        .overlay {
            if store.isIndexing && store.index.notes.isEmpty {
                ProgressView("Reading Vault…")
            } else if store.isSearching && noteCount == 0 {
                ContentUnavailableView.search(text: store.searchText)
            } else if noteCount == 0 {
                ContentUnavailableView("No Notes", systemImage: "note.text")
            }
        }
        .navigationTitle(store.sidebarTitle)
        .navigationSubtitle("\(noteCount) notes")
        .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 420)
        .toolbar {
            ToolbarItem {
                Picker("Sort By", selection: $store.sort) {
                    ForEach(NoteSort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .disabled(store.isSearching)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { store.newNote() } label: { Label("New Note", systemImage: "square.and.pencil") }
                    .help("New note")
            }
        }
    }

    private func rows(_ notes: [NoteRecord]) -> some View {
        ForEach(notes) { note in
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label { Text(note.title).lineLimit(1) } icon: { if store.isPinned(note.id) { Image(systemName: "pin.fill") } }
                        .labelStyle(.titleAndIcon)
                    if let snippet = store.snippets[note.id] {
                        Text(snippet).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text(store.sort.date(of: note), format: .dateTime.month(.abbreviated).day().year())
                        if (!store.isFolderView || store.isSearching) && !note.folder.isEmpty { Text(note.folder).lineLimit(1) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let picture = store.index.thumbnailAttachment(for: note.id) { NoteThumbnail(attachment: picture) }
            }
            .tag(note.id)
            .contextMenu {
                Button(store.isPinned(note.id) ? "Unpin" : "Pin", systemImage: store.isPinned(note.id) ? "pin.slash" : "pin") { store.togglePin(note.id) }
                Button("Rename…", systemImage: "pencil") { store.beginRename(note.id) }
                Divider()
                Button("Move to Trash", systemImage: "trash", role: .destructive) { store.trash(note.id) }
            }
        }
    }
}
