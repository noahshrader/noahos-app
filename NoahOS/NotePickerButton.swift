import SwiftUI

/// A button that shows a note and opens a search of the workspace's notes to choose another from.
struct NotePickerButton: View {
    @Environment(WorkspaceStore.self) private var store
    /// The path of the note chosen. One that is not a note of the workspace (it was moved or deleted) is shown in red.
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
        return chosen?.title ?? NotePath.title(of: selection)
    }

    private var picker: some View {
        VStack(spacing: 0) {
            TextField("Search notes", text: $query).textFieldStyle(.roundedBorder).padding(10)
            Divider()
            List(store.index.notes(withPathContaining: query)) { note in
                Button {
                    choose(note.id); isPresented = false
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.title)
                        if !note.folder.isEmpty { Text(note.folder).themedFont(.caption).foregroundStyle(.secondary) }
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
