import SwiftUI

/// Asks for the vault folder until there is one (`PhoneTabs` shows the picker), then shows its notes.
struct VaultRootView: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        Group {
            if vault.vaultURL == nil {
                ContentUnavailableView {
                    Label("Choose your vault", systemImage: "folder")
                } description: {
                    Text(vault.errorMessage ?? "Pick the folder in iCloud Drive that holds your notes. NoahOS remembers it.")
                } actions: {
                    Button("Choose Folder") { vault.isChoosingFolder = true }.buttonStyle(.borderedProminent)
                }
            } else {
                VaultSplitView()
            }
        }
        .alert("NoahOS", isPresented: Binding(get: { vault.notice != nil }, set: { if !$0 { vault.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(vault.notice ?? "") }
    }
}

/// What Progress and the Feed say until the vault has been chosen (in Notes).
struct NeedsVault: View {
    var body: some View {
        ContentUnavailableView("Choose your vault", systemImage: "folder", description: Text("Pick the folder that holds your notes in Notes first."))
    }
}
