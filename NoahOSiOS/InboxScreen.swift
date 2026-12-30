import SwiftUI

/// The inbox: the folder chosen in Settings, with the folders in it, in More (`FolderTabScreen`, `PhoneWorkspace.inboxTab`), which opens in the notes of the folder. The folder is
/// left out of the Notes tab's folders (`PhoneWorkspace.sidebarFolders`).
struct InboxScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace

    var body: some View {
        @Bindable var workspace = workspace
        FolderTabScreen(folder: workspace.inboxFolderNode, place: $workspace.inboxTab) {
            EmptyState("No Inbox Folder", systemImage: InboxSettings.symbol) { Text("Choose one in NoahOS’s Settings, under Inbox.") }
        }
    }
}
