import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(VaultStore.self) private var store
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var store = store
        Group {
            if store.vaultURL == nil {
                ContentUnavailableView {
                    Label("No Vault Selected", systemImage: "folder")
                } description: {
                    Text("Choose the folder that holds your Markdown notes. Nothing in it is changed.")
                } actions: {
                    Button("Choose Vault Folder…") { store.isPickingFolder = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                NavigationSplitView {
                    SidebarView()
                } content: {
                    NoteListView()
                } detail: {
                    NoteDetailView()
                }
                .searchable(text: $store.searchText, prompt: "Search")
                .searchFocused($searchFocused)
                .onChange(of: store.searchFocusRequests) { searchFocused = true }
            }
        }
        .alert(promptTitle, isPresented: Binding(get: { store.prompt != nil }, set: { if !$0 { store.prompt = nil } }), presenting: store.prompt) { prompt in
            if prompt.asksForName { TextField("Name", text: $store.promptText) }
            Button(prompt.confirmLabel) { store.submit(prompt) }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .alert("Please Note", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.notice ?? "")
        }
        .alert("Couldn’t Finish That", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .fileImporter(isPresented: $store.isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.choose(url) }
        }
    }

    private var promptTitle: String { store.prompt?.title ?? "" }
}

private extension Prompt {
    var asksForName: Bool { if case .createLinked = self { false } else { true } }
    var title: String {
        switch self {
        case .newFolder: "New Folder"
        case .rename: "Rename Note"
        case .createLinked(let name, _): "Create “\(name)”?"
        }
    }
    var confirmLabel: String { if case .createLinked = self { "Create" } else { "OK" } }
    var message: String {
        switch self {
        case .newFolder: "Enter a name for the folder."
        case .rename: "Links to this note in other notes are updated to match."
        case .createLinked(_, let folder): "No note with that name exists yet. It will be created \(folder.isEmpty ? "at the top of the vault" : "in “\(folder)”")."
        }
    }
}
