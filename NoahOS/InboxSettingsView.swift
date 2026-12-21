import SwiftUI

/// Inbox: turn it on, and choose the folder it is kept in. While it is on, the inbox is shown at the top of the sidebar (a tab of its own on the phone), nothing
/// is added to its folder, and the folder is not renamed, moved or deleted (`InboxSettings`).
struct InboxSettingsSection: View {
    @Environment(VaultStore.self) private var store

    private var isEnabled: Binding<Bool> { Binding(get: { store.state.inbox.enabled }, set: { on in store.updateState { $0.inbox.enabled = on } }) }
    private var folder: Binding<String> { Binding(get: { store.state.inbox.folder }, set: { folder in store.updateState { $0.inbox.folder = folder } }) }

    var body: some View {
        Section {
            Text("What arrives to be sorted later is put in the inbox's folder, shown at the top of the sidebar. While the inbox is enabled nothing can be added to it from the app, and its folder cannot be renamed, moved or deleted; the notes in it are sorted out like any notes. The folder need not exist yet.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("Enable inbox", isOn: isEnabled)
                .disabled(store.vaultURL == nil)
            Picker("Inbox folder", selection: folder) {
                ForEach(store.folderChoices(including: store.state.inbox.folder), id: \.self) { Text($0.isEmpty ? "Vault root" : $0).tag($0) }
            }
            .disabled(store.vaultURL == nil || !store.state.inbox.enabled)
            if store.vaultURL == nil { Text("Open a vault to change these settings.").font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Inbox")
        }
    }
}
