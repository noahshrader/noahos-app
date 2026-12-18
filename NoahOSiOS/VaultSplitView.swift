import SwiftUI

/// Folders, then the notes of the folder, then the note: three columns on an iPad, a stack of three screens on an iPhone.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void

    var body: some View {
        NavigationSplitView {
            FolderSidebar(choosesFolder: choosesFolder)
        } content: {
            NoteListScreen()
        } detail: {
            if let id = vault.noteSelection, let note = vault.index.notesByID[id] {
                NoteReaderScreen(note: note)
            } else {
                ContentUnavailableView("No note selected", systemImage: "doc.text")
            }
        }
    }
}

/// All Notes, the vault's folders in the order the vault keeps them, and the tags.
private struct FolderSidebar: View {
    @Environment(PhoneVault.self) private var vault
    let choosesFolder: () -> Void

    var body: some View {
        @Bindable var vault = vault
        List(selection: $vault.sidebarSelection) {
            Label("All Notes", systemImage: "tray.full").tag(SidebarItem.allNotes)
            if !vault.folderTree.isEmpty {
                Section("Folders") {
                    OutlineGroup(vault.folderTree, children: \.children) { folder in
                        Label(folder.name, systemImage: "folder").badge(folder.ownCount).tag(SidebarItem.folder(folder.id))
                    }
                }
            }
            if !vault.index.tags.isEmpty {
                Section("Tags") {
                    ForEach(vault.index.tags, id: \.name) { tag in
                        Label(tag.name, systemImage: "number").badge(tag.count).tag(SidebarItem.tag(tag.name))
                    }
                }
            }
            if let message = vault.errorMessage { Text(message).foregroundStyle(.red) }
            Section { } footer: { Text(summary) }
        }
        .navigationTitle("NoahOS")
        .refreshable { vault.rescan() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Vault", systemImage: "ellipsis.circle") {
                    Button("Choose Another Folder…", systemImage: "folder", action: choosesFolder)
                    Button("Reload", systemImage: "arrow.clockwise") { vault.rescan() }
                }
            }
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
