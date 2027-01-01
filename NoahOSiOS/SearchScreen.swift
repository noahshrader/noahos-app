import SwiftUI

/// The search button of a screen's top bar: a magnifying glass that brings up the search page, in a bubble of its own at the right of the bar. A
/// screen puts it first, before its other buttons, which are then a bubble beside it (the spacer ends this one). There is nothing to search before
/// the workspace is chosen.
struct SearchToolbarItem: ToolbarContent {
    @Environment(PhoneWorkspace.self) private var workspace

    var body: some ToolbarContent {
        if workspace.workspaceURL != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Search", systemImage: "magnifyingglass") { workspace.beginSearch() }.barIcon()
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
    }
}

/// The search page: what a search finds, and nothing else (empty until something is typed), over whichever screen its button was tapped
/// on. Its field is the one that types, with the keyboard up: it opens out from the button to the left across the top, and the button stays
/// as the close. Choosing a note ends the search and shows the note in Notes, and so does pulling the keyboard down (a way to cancel, as in Apple Notes); the
/// keyboard's Search key puts it away and keeps what was found.
struct SearchScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(PhoneNavigation.self) private var navigation
    @State private var noteToDelete: NoteRecord?
    @FocusState private var isTyping: Bool
    /// Whether the keyboard was put away with its Search key, which keeps the results, and not pulled down, which cancels.
    @State private var keepsResults = false

    var body: some View {
        NavigationStack {
            List(selection: .opening(open)) {
                ForEach(workspace.searchResults) { note in
                    PhoneNoteRow(model: workspace.rowModel(of: note, detail: workspace.snippets[note.id] ?? note.folder), requestDelete: { noteToDelete = note }).equatable().tag(note.id)
                        .ruledRow(endsSection: false)
                }
            }
            .listStyle(.plain)
            .paperPage()
            .confirmingNoteDeletion(of: $noteToDelete, in: workspace)
            .overlay {
                if workspace.isSearching && workspace.searchResults.isEmpty { ContentUnavailableView.search(text: workspace.searchText) }
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbarVisibility(.hidden, for: .navigationBar)
            .safeAreaBar(edge: .top, spacing: 0) { SearchBar(isTyping: $isTyping, keepsResults: $keepsResults) }
            .onChange(of: isTyping) { _, isTyping in
                if isTyping { keepsResults = false }
                else if !keepsResults && noteToDelete == nil { workspace.endSearch() }      // a confirmation over the results takes the focus too
            }
        }
        .background(Color(.systemBackground))
    }

    private func open(_ id: String) {
        workspace.open(noteID: id)
        navigation.show(id, in: workspace)
    }
}

/// The search field and the close button, in the place of the top bar's buttons.
private struct SearchBar: View {
    @Environment(PhoneWorkspace.self) private var workspace
    var isTyping: FocusState<Bool>.Binding
    @Binding var keepsResults: Bool
    /// Whether the field has opened out yet, which it does as the page appears.
    @State private var isOpen = false

    var body: some View {
        @Bindable var workspace = workspace
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if isOpen {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search", text: $workspace.searchText)
                            .focused(isTyping)
                            .onAppear { isTyping.wrappedValue = true }      // once the field is there: a focus asked for before it is would be dropped, as a keyboard pulled down
                            .submitLabel(.search)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { keepsResults = true; isTyping.wrappedValue = false }        // the keyboard goes, the results stay
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .contentShape(Capsule())
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .transition(.scale(scale: 0.2, anchor: .trailing).combined(with: .opacity))
                }
                Button { isTyping.wrappedValue = false; workspace.endSearch() } label: {      // the keyboard goes down with the page, not after its fade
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
        }
    }
}
