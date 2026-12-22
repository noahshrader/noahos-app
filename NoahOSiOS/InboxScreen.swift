import SwiftUI

/// The inbox: the folder chosen in Settings on the Mac, with the folders in it, in a tab of their own (`FolderTab`, `PhoneVault.inboxTab`),
/// which opens in the notes of the folder. The folder is left out of the Notes tab's folders.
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
                ContentUnavailableView("No inbox folder", systemImage: "tray", description: Text("Choose one in NoahOS's Settings on the Mac, under Inbox."))
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
