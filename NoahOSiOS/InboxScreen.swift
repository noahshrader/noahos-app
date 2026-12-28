import SwiftUI

/// The inbox: the folder chosen in Settings, with the folders in it, in More (`FolderTabScreen`, `PhoneVault.inboxTab`), which opens in the notes of the folder. The folder is
/// left out of the Notes tab's folders (`PhoneVault.sidebarFolders`).
struct InboxScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        FolderTabScreen(folder: vault.inboxFolderNode, place: $vault.inboxTab) {
            ContentUnavailableView("No Inbox Folder", systemImage: InboxSettings.symbol, description: Text("Choose one in NoahOS’s Settings, under Inbox."))
        }
    }
}
