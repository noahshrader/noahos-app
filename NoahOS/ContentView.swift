import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(VaultStore.self) private var store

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
            }
        }
        .alert("About Your Edits", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.notice ?? "")
        }
        .alert("Vault Folder", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .fileImporter(isPresented: $store.isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.choose(url) }
        }
    }
}
