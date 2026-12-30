import SwiftUI

/// Asks for the workspace folder until there is one (`PhoneTabs` shows the picker), then shows its notes.
struct WorkspaceRootView: View {
    @Environment(PhoneWorkspace.self) private var workspace

    var body: some View {
        Group {
            if workspace.workspaceURL == nil {
                EmptyState(title: "Choose Your Workspace", systemImage: "folder") {
                    Text("Pick the folder in iCloud Drive that holds your notes. NoahOS remembers it.")
                } actions: {
                    Button("Choose Folder") { workspace.isChoosingFolder = true }.buttonStyle(.borderedProminent)
                }
            } else {
                WorkspaceSplitView()
            }
        }
    }
}

/// What Home and the Feed say until the workspace has been chosen (in Notes).
struct NeedsWorkspace: View {
    var body: some View {
        EmptyState("Choose Your Workspace", systemImage: "folder") { Text("Pick the folder that holds your notes in Notes first.") }
    }
}
