import SwiftUI
import UniformTypeIdentifiers

/// Asks for the vault folder until there is one, then shows its notes.
struct VaultRootView: View {
    @Environment(PhoneVault.self) private var vault
    @State private var isPicking = false

    var body: some View {
        Group {
            if vault.url == nil {
                ContentUnavailableView {
                    Label("Choose your vault", systemImage: "folder")
                } description: {
                    Text(vault.errorMessage ?? "Pick the folder in iCloud Drive that holds your notes. NoahOS remembers it.")
                } actions: {
                    Button("Choose Folder") { isPicking = true }.buttonStyle(.borderedProminent)
                }
                .phoneTabBar()
            } else {
                VaultSplitView(choosesFolder: { isPicking = true })
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { vault.choose($0) }
        .alert("NoahOS", isPresented: Binding(get: { vault.notice != nil }, set: { if !$0 { vault.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(vault.notice ?? "") }
    }
}

/// What Goals and the Feed say until the vault has been chosen (in Notes).
struct NeedsVault: View {
    var body: some View {
        ContentUnavailableView("Choose your vault", systemImage: "folder", description: Text("Pick the folder that holds your notes in Notes first."))
    }
}
