import SwiftUI

/// The search page: what a search finds, and nothing else (empty until something is typed), over whichever screen its field was tapped
/// on. Its bar's field is the one that types (`PhoneSearch.page`). Choosing a note ends the search and shows the note in Notes.
struct SearchScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @State private var noteToDelete: NoteRecord?

    var body: some View {
        NavigationStack {
            List(selection: Binding(get: { nil as String? }, set: { if let id = $0 { open(id) } })) {
                ForEach(vault.searchResults) { note in
                    NoteRow(note: note, detail: vault.snippets[note.id] ?? note.folder, requestDelete: { noteToDelete = note }).tag(note.id)
                }
            }
            .listStyle(.plain)
            .confirmingNoteDeletion(of: $noteToDelete) { vault.delete($0.id) }
            .overlay {
                if vault.isSearching && vault.searchResults.isEmpty { ContentUnavailableView.search(text: vault.searchText) }
            }
            .phoneTabBar(search: .page)
        }
        .background(Color(.systemBackground))
        .ignoresSafeArea()
    }

    private func open(_ id: String) {
        vault.open(noteID: id)
        navigation.place = .notes
    }
}
