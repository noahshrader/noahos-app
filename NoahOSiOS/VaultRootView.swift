import SwiftUI

/// Asks for the vault folder until there is one (`PhoneTabs` shows the picker), then shows its notes.
struct VaultRootView: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        Group {
            if vault.vaultURL == nil {
                ContentUnavailableView {
                    Label("Choose Your Vault", systemImage: "folder")
                } description: {
                    Text("Pick the folder in iCloud Drive that holds your notes. NoahOS remembers it.")
                } actions: {
                    Button("Choose Folder") { vault.isChoosingFolder = true }.buttonStyle(.borderedProminent)
                }
            } else {
                VaultSplitView()
            }
        }
    }
}

/// What Progress and the Feed say until the vault has been chosen (in Notes).
struct NeedsVault: View {
    var body: some View {
        ContentUnavailableView("Choose Your Vault", systemImage: "folder", description: Text("Pick the folder that holds your notes in Notes first."))
    }
}
