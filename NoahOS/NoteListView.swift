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
        .overlay {
            if store.isIndexing && store.index.notes.isEmpty {
                ProgressView("Reading Vault…")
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
                    ForEach(NoteSort.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private func rows(_ notes: [NoteRecord]) -> some View {
        ForEach(notes) { note in
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).lineLimit(1)
                HStack(spacing: 6) {
                    Text(store.sort.date(of: note), format: .dateTime.month(.abbreviated).day().year())
                    if !store.isFolderView && !note.folder.isEmpty { Text(note.folder).lineLimit(1) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .tag(note.id)
        }
    }
}
