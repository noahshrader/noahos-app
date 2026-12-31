import SwiftUI

/// Search over the whole workspace, as a panel floating over the window: type, move through the results with the arrow keys,
/// Return opens the one that is highlighted. The results are `WorkspaceStore.searchResults`; the list behind is not touched.
struct SearchOverlay: View {
    private static let width: CGFloat = 640
    private static let resultsHeight: CGFloat = 380
    private static let shownResults = 50

    @Environment(WorkspaceStore.self) private var store
    @FocusState private var fieldFocused: Bool
    @State private var highlighted = 0
    @State private var resultsContentHeight: CGFloat = 0

    private var results: [NoteRecord] { Array(store.searchResults.prefix(Self.shownResults)) }

    var body: some View {
        @Bindable var store = store
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)   // a hint that the window is behind the panel, not a curtain
                .ignoresSafeArea()      // over the top strip too, which the window lays out itself
                .contentShape(Rectangle())
                .onTapGesture { store.dismissSearch() }
            VStack(spacing: 0) {
                TextField("Search notes", text: $store.searchText)
                    .textFieldStyle(.plain)
                    .themedFont(size: 20)
                    .padding(.horizontal, 20).padding(.vertical, 16)
                    .focused($fieldFocused)
                    .onSubmit(openHighlighted)
                    .onKeyPress(.upArrow) { move(by: -1); return .handled }
                    .onKeyPress(.downArrow) { move(by: 1); return .handled }
                    .onKeyPress(.escape) { store.dismissSearch(); return .handled }
                Color.primary.opacity(Palette.Fill.strong).frame(height: 1)   // `Divider` is nearly white on this material
                content
            }
            .frame(width: Self.width)
            .background(.regularMaterial, in: RoundedRectangle(radius: Radius.overlay))
            .overlay(RoundedRectangle(radius: Radius.overlay).strokeBorder(Color(Palette.hairline), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
            .padding(.top, 90)
        }
        .onAppear { fieldFocused = true }
        .onChange(of: store.searchResults.map(\.id)) { highlighted = 0 }
    }

    @ViewBuilder private var content: some View {
        if results.isEmpty {
            Text(store.isSearching ? "No notes found" : "Search the titles and text of every note")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { position, note in
                            ResultRow(note: note, snippet: store.snippets[note.id], isHighlighted: position == highlighted)
                                .id(note.id)
                                .onTapGesture { store.open(noteID: note.id, focus: true) }
                                .onContinuousHover { phase in if case .active = phase { highlighted = position } }
                        }
                    }
                    .padding(8)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { resultsContentHeight = $0 }
                }
                .frame(height: min(resultsContentHeight, Self.resultsHeight))
                .onChange(of: highlighted) { if results.indices.contains(highlighted) { proxy.scrollTo(results[highlighted].id) } }
            }
        }
    }

    private func move(by step: Int) {
        guard !results.isEmpty else { return }
        highlighted = min(max(highlighted + step, 0), results.count - 1)
    }

    private func openHighlighted() {
        guard results.indices.contains(highlighted) else { return }
        store.open(noteID: results[highlighted].id, focus: true)
    }
}

private struct ResultRow: View {
    let note: NoteRecord
    let snippet: String?
    let isHighlighted: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: Notes.symbol).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).lineLimit(1)
                if let snippet { Text(snippet).themedFont(.caption).lineLimit(1).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            if !note.folder.isEmpty { Text(note.folder).themedFont(.callout).lineLimit(1).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(radius: Radius.row).fill(isHighlighted ? Color.primary.opacity(Palette.Fill.strong) : .clear))
        .contentShape(Rectangle())
    }
}
