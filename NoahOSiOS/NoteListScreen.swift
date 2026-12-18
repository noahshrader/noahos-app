import SwiftUI

/// Every note in the vault, newest edit first, with a mark on the ones that are still only in iCloud.
struct NoteListScreen: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(vault.notes) { note in
                    NavigationLink(value: note) { NoteRow(note: note) }
                }
                if let message = vault.errorMessage { Text(message).foregroundStyle(.red) }
                Section { } footer: { Text(summary) }
            }
            .listStyle(.plain)
            .navigationTitle("Notes")
            .navigationDestination(for: NoteRecord.self) { NoteTextScreen(note: $0) }
            .refreshable { vault.rescan() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Vault", systemImage: "ellipsis.circle") {
                        Button("Choose Another Folder…", systemImage: "folder", action: choosesFolder)
                        Button("Reload", systemImage: "arrow.clockwise") { vault.rescan() }
                    }
                }
            }
            .overlay { if vault.notes.isEmpty && !vault.isScanning { ContentUnavailableView("No notes", systemImage: "doc.text", description: Text("This folder has no Markdown notes.")) } }
        }
    }

    private var summary: String {
        let index = vault.index
        var parts = ["\(index.notes.count) notes"]
        if index.skippedContentCount > 0 { parts.append("\(index.skippedContentCount) not downloaded") }
        parts.append(vault.isScanning ? "scanning…" : String(format: "scanned in %.1f s", index.indexSeconds))
        return parts.joined(separator: " · ")
    }
}

private struct NoteRow: View {
    let note: NoteRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(note.title).font(.headline).lineLimit(1)
                if note.contentSkipped { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
            }
            Text([note.folder.isEmpty ? nil : note.folder, note.modified.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
