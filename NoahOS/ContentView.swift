import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var store = store
        Group {
            if store.workspaceURL == nil {
                ContentUnavailableView {
                    Label("No Workspace Selected", systemImage: "folder")
                } description: {
                    Text("Choose the folder that holds your Markdown notes. Nothing in it is changed.")
                } actions: {
                    Button("Choose Workspace Folder…") { store.isPickingFolder = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                AppShell()
            }
        }
        .alert(promptTitle, isPresented: .isPresent($store.prompt), presenting: store.prompt) { prompt in
            if prompt.asksForName { TextField("Name", text: $store.promptText) }
            Button(prompt.confirmLabel) { store.submit(prompt) }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .showsWorkspaceMessages(of: store)
        .fileImporter(isPresented: $store.isPickingFolder, allowedContentTypes: [.folder]) { store.choose($0) }
        .task(id: store.workspaceURL) { store.reopenWindows(using: openWindow) }      // the notes that were in windows of their own when the person left this workspace
    }

    private var promptTitle: String { store.prompt?.title ?? "" }
}

private extension Prompt {
    var asksForName: Bool { if case .createLinked = self { false } else { true } }
    var title: String {
        switch self {
        case .rename: "Rename Note"
        case .createLinked(let name, _): "Create “\(name)”?"
        case .newFolder: "New Folder"
        }
    }
    var confirmLabel: String {
        switch self {
        case .rename: "Rename"
        case .createLinked, .newFolder: "Create"
        }
    }
    var message: String {
        switch self {
        case .rename: "Links to this note in other notes are updated to match."
        case .newFolder(let parent): parent.isEmpty ? "In the workspace" : "In “\(FolderPath.name(of: parent))”"
        case .createLinked(_, let folder): "No note with that name exists yet. It will be created \(folder.isEmpty ? "at the top of the workspace" : "in “\(folder)”")."
        }
    }
}
