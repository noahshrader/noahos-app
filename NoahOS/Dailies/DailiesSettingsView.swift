import SwiftUI

/// Dailies: keep them, and choose the template each day's note is made from and the planner folder, where the years are kept.
struct DailiesSettingsSection: View {
    @Environment(DailiesModel.self) private var model

    var body: some View {
        Section {
            Text("Every day gets a note in the year's folder in the planner folder, made from the template and pinned at the top; the day before's is unpinned. The year's folder is shown under Home as a shortcut to its notes, as well as in the planner folder; when the year ends, the next year's takes its place.")
                .font(.callout).foregroundStyle(.secondary)

            Toggle("Enable dailies", isOn: Binding(get: { model.settings.enabled }, set: { model.setEnabled($0) }))
                .disabled(!model.hasVault)

            LabeledContent("Template") {
                NotePickerButton(selection: model.settings.template) { model.setTemplate($0) }
                    .disabled(!model.hasVault)
            }

            Picker("Planner folder", selection: Binding(get: { model.plannerFolder }, set: { model.setPlannerFolder($0) })) {
                ForEach(model.plannerChoices, id: \.self) { Text($0).tag($0) }
            }
            .disabled(!model.hasVault)

            if !model.hasVault { Text("Open a vault to change these settings.").font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Dailies")
        }
    }
}

/// A button that shows a note and opens a search of the vault's notes to choose another from.
struct NotePickerButton: View {
    @Environment(VaultStore.self) private var store
    /// The path of the note chosen. One that is not a note of the vault (it was moved or deleted) is shown in red.
    let selection: String?
    let choose: (String?) -> Void
    @State private var isPresented = false
    @State private var query = ""

    var body: some View {
        Button { isPresented = true } label: {
            Text(label).foregroundStyle(selection != nil && chosen == nil ? .red : .primary)
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { picker }
    }

    private var chosen: NoteRecord? { selection.flatMap { store.index.notesByID[$0] } }

    private var label: String {
        guard let selection else { return "Choose a note…" }
        return chosen?.title ?? (FolderPath.name(of: selection) as NSString).deletingPathExtension
    }

    /// The notes whose path has every word of the search, the vault's order, the first few.
    private var matches: [NoteRecord] {
        let words = query.split(separator: " ")
        return Array(store.index.notes.filter { note in words.allSatisfy { note.id.localizedCaseInsensitiveContains($0) } }.prefix(40))
    }

    private var picker: some View {
        VStack(spacing: 0) {
            TextField("Search notes", text: $query).textFieldStyle(.roundedBorder).padding(10)
            Divider()
            List(matches) { note in
                Button {
                    choose(note.id); isPresented = false
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.title)
                        if !note.folder.isEmpty { Text(note.folder).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            if selection != nil {
                Divider()
                Button("No Template") { choose(nil); isPresented = false }.buttonStyle(.plain).foregroundStyle(.secondary).padding(8)
            }
        }
        .frame(width: 320, height: 340)
    }
}
