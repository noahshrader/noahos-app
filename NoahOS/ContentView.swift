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
                AppShell()
            }
        }
        .alert(promptTitle, isPresented: Binding(get: { store.prompt != nil }, set: { if !$0 { store.prompt = nil } }), presenting: store.prompt) { prompt in
            if prompt.asksForName { TextField("Name", text: $store.promptText) }
            Button(prompt.confirmLabel) { store.submit(prompt) }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .showsVaultMessages()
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

/// What the vault has to tell the person, as alerts: notices (such as edits that were kept as a copy) and errors. Every window
/// that can cause them shows them.
private struct VaultMessages: ViewModifier {
    @Environment(VaultStore.self) private var store

    func body(content: Content) -> some View {
        content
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
    }
}

extension View {
    func showsVaultMessages() -> some View { modifier(VaultMessages()) }
}
