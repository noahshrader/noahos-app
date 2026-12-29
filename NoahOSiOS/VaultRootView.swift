import SwiftUI

/// Asks for the vault folder until there is one (`PhoneTabs` shows the picker), then shows its notes.
struct VaultRootView: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        Group {
            if vault.vaultURL == nil {
                EmptyState(title: "Choose Your Vault", systemImage: "folder") {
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

/// What Home and the Feed say until the vault has been chosen (in Notes).
struct NeedsVault: View {
    var body: some View {
        EmptyState("Choose Your Vault", systemImage: "folder") { Text("Pick the folder that holds your notes in Notes first.") }
    }
}
