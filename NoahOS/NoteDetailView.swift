import SwiftUI

struct NoteDetailView: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let editor = store.editor {
            NoteEditorScreen(editor: editor)
        } else {
            ContentUnavailableView("No Note Selected", systemImage: "note.text")
        }
    }
}

/// A note's text, under its title, with the alerts of its editor: in the main window and in a note's own window.
struct NoteEditorScreen: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    @Bindable var editor: NoteEditor

    var body: some View {
        EditorTextView(editor: editor, header: AnyView(header))      // the same text view for every note
        .overlay {
            switch editor.status {
            case .loading:
                ProgressView()
            case .failed:
                ContentUnavailableView("Can't Read This Note", systemImage: "exclamationmark.triangle",
                                       description: Text("The file could not be read. If it is stored in iCloud it may not have downloaded yet."))
                    .background(.background)
            case .ready, .readOnly:
                EmptyView()
            }
        }
        .task(id: store.index.notesByID[editor.noteID]) { await editor.diskMayHaveChanged() }   // the index saw the file change
        .noteSessionAlerts(editor.file)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            TitleField(editor: editor, name: store.displayedTitle(of: editor.noteID), typography: typography, commit: { store.rename(editor.noteID, to: $0) })
                .id(ObjectIdentifier(editor))      // one field for each editor, which a rename does not change
            if case .readOnly(let why) = editor.status {
                Label(why, systemImage: "lock").font(typography.font(.listDetail)).foregroundStyle(.secondary)
            } else if editor.changedOnDisk {
                Label("This note changed on disk. Saving will ask which version to keep.", systemImage: "exclamationmark.triangle")
                    .font(typography.font(.listDetail)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 25)   // in line with the text, which is inset by the text view and its line padding
        .padding(.top, NoteTitleSpacing.top).padding(.bottom, NoteTitleSpacing.bottom)
        .environment(\.typography, typography)   // the text view hosts this on its own, outside the window's environment
        .textSelection(.enabled)
    }
}

/// The right column's header: the formatting controls, in line with the note's text, and at the far right the right sidebar's button.
struct DetailToolbar: View {
    /// The icons' own padding, so that their glyphs (not their boxes) start where the text does.
    private static let glyphInset = (HeaderIcon.boxSide - HeaderIcon.glyphSize) / 2
    /// Where the note's text starts: the text view's inset and its line padding.
    private static let textInset: CGFloat = 25
    /// The room right of the header's last icon, in the note's column and in the window's top right corner alike.
    static let trailingInset: CGFloat = 14

    /// The note the controls act on, if there is one.
    let editor: NoteEditor?

    var body: some View {
        HStack(spacing: 0) {
            if let editor { FormatBar(editor: editor) }
            Spacer(minLength: 12)
        }
        .padding(.leading, Self.textInset - Self.glyphInset)
        .padding(.trailing, Self.trailingInset)
        .frame(height: WindowLayout.topStripHeight)
    }
}

/// A row of the formatting controls: the same actions as the Format menu, for the text at the caret.
private struct FormatBar: View {
    let editor: NoteEditor

    var body: some View {
        let f = editor.format
        HStack(spacing: HeaderIcon.spacing) {
            Menu {
                Toggle("Body", isOn: Binding(get: { f.isBody }, set: { _ in editor.formatting.toggle(.body) }))
                HeadingLevelItems(editor: editor)
            } label: { HeaderIcon(systemImage: "textformat.size", isOn: f.heading != nil) }
                .menuStyle(.button).buttonStyle(HeaderIconButtonStyle()).menuIndicator(.hidden).fixedSize()
                .help("Heading")
            ForEach(FormatAction.emphasis, id: \.self) { action in toggle(action, f) }
            separator
            ForEach(FormatAction.blocks, id: \.self) { action in toggle(action, f) }
            toggle(.code, f)
            separator
            toggle(.codeBlock, f)
            button("Table", "tablecells") { $0.insertTable() }
        }
        .disabled(editor.status != .ready)
    }

    private var separator: some View { Divider().frame(height: 16).padding(.horizontal, 4) }

    private func toggle(_ action: FormatAction, _ format: CaretFormat) -> some View {
        button(action.title, action.symbol, isOn: action.isOn(format)) { action.perform(in: $0.formatting) }
    }

    private func button(_ title: String, _ symbol: String, isOn: Bool = false, _ action: @escaping (NoteEditor) -> Void) -> some View {
        Button { action(editor) } label: { HeaderIcon(systemImage: symbol, isOn: isOn) }
            .buttonStyle(HeaderIconButtonStyle())
            .help(title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
