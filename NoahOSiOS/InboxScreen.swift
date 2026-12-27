import SwiftUI

/// The inbox: the folder chosen in Settings, with the folders in it, in a tab of its own (`FolderTab`, `PhoneVault.inboxTab`),
/// which opens in the notes of the folder. The folder is left out of the Notes tab's folders (`PhoneVault.sidebarFolders`).
struct InboxScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        if vault.vaultURL == nil {
            NavigationStack { NeedsVault() }
        } else if let inbox = vault.inboxFolderNode {
            FolderTab(root: inbox.id, folder: $vault.inboxTab.folder, note: $vault.inboxTab.note)
        } else {
            NavigationStack {
                ContentUnavailableView("No Inbox Folder", systemImage: "tray", description: Text("Choose one in NoahOS’s Settings, under Inbox."))
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
