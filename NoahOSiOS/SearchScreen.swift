import SwiftUI

/// The search button of a screen's top bar: a magnifying glass that brings up the search page, in a bubble of its own at the right of the bar. A
/// screen puts it first, before its other buttons, which are then a bubble beside it (the spacer ends this one). There is nothing to search before
/// the vault is chosen.
struct SearchToolbarItem: ToolbarContent {
    @Environment(PhoneVault.self) private var vault

    var body: some ToolbarContent {
        if vault.vaultURL != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Search", systemImage: "magnifyingglass") { vault.beginSearch() }
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
    }
}

/// The search page: what a search finds, and nothing else (empty until something is typed), over whichever screen its button was tapped
/// on. Its field is the one that types, with the keyboard up: it opens out from the button to the left across the top, and the button stays
/// as the close. Choosing a note ends the search and shows the note in Notes.
struct SearchScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(PhoneNavigation.self) private var navigation
    @State private var noteToDelete: NoteRecord?

    var body: some View {
        NavigationStack {
            List(selection: Binding(get: { nil as String? }, set: { if let id = $0 { open(id) } })) {
                ForEach(vault.searchResults) { note in
                    NoteRow(model: vault.rowModel(of: note, detail: vault.snippets[note.id] ?? note.folder), requestDelete: { noteToDelete = note }).equatable().tag(note.id)
                }
            }
            .listStyle(.plain)
            .confirmingDeletion(of: $noteToDelete, kind: .note, named: \.title) { vault.trash($0.id) }
            .overlay {
                if vault.isSearching && vault.searchResults.isEmpty { ContentUnavailableView.search(text: vault.searchText) }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .safeAreaBar(edge: .top, spacing: 0) { SearchBar() }
        }
        .background(Color(.systemBackground))
    }

    private func open(_ id: String) {
        vault.open(noteID: id)
        navigation.show(id, in: vault)
    }
}

/// The search field and the close button, in the place of the top bar's buttons.
private struct SearchBar: View {
    @Environment(PhoneVault.self) private var vault
    @FocusState private var isTyping: Bool
    /// Whether the field has opened out yet, which it does as the page appears.
    @State private var isOpen = false

    var body: some View {
        @Bindable var vault = vault
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if isOpen {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search", text: $vault.searchText)
                            .focused($isTyping)
                            .submitLabel(.search)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { isTyping = false }        // the keyboard goes, the results stay
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .contentShape(Capsule())
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .transition(.scale(scale: 0.2, anchor: .trailing).combined(with: .opacity))
                }
                Button { vault.endSearch() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel("Close Search")
            }
        }
        .padding(.horizontal, 16)
        .onAppear {
            withAnimation(.smooth) { isOpen = true }
            isTyping = true
        }
    }
}
