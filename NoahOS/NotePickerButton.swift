import SwiftUI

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
            Text(label.text).foregroundStyle(label.isMissing ? .red : .primary)
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { picker }
    }

    private var label: (text: String, isMissing: Bool) {
        guard let selection else { return ("Choose a note…", false) }
        let chosen = store.index.chosenTitle(selection)
        return (chosen.title, chosen.isMissing)
    }

    private var picker: some View {
        VStack(spacing: 0) {
            TextField("Search notes", text: $query).textFieldStyle(.roundedBorder).padding(10)
            Divider()
            List(store.index.notes(withPathContaining: query)) { note in
                Button {
                    choose(note.id); isPresented = false
                } label: {
                    NotePickerRow(note: note).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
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
