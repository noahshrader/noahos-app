import SwiftUI

/// General: what applies to the whole vault.
struct GeneralSettingsSection: View {
    @Environment(VaultStore.self) private var store

    private var sort: Binding<NoteSort> { Binding(get: { store.state.defaultSort }, set: { sort in store.updateState { $0.defaultSort = sort } }) }

    var body: some View {
        Section {
            Picker("Default sort", selection: sort.field) {
                ForEach(NoteSortField.allCases) { Text($0.label).tag($0) }
            }
            .disabled(store.vaultURL == nil)
            Picker("Default order", selection: sort.direction) {
                ForEach(NoteSortDirection.allCases) { Text($0.label).tag($0) }
            }
            .disabled(store.vaultURL == nil)
            Text("How notes are listed in every folder, except those you sorted yourself with Sort By in the list's header. Sorting All Notes or a tag changes this too.")
                .font(.callout).foregroundStyle(.secondary)
            if store.vaultURL == nil { Text("Open a vault to change these settings.").font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("General")
        }
    }
}
