import SwiftUI

struct NoteDetailView: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let editor = store.editor {
            NoteEditorPane(editor: editor)
        } else {
            NoNoteSelectedView()
        }
    }
}

/// A note's text, under its title, with the alerts of its editor: in the main window, in a note's own window and, for the Scratchpad, in the right sidebar.
struct NoteEditorPane: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    @Bindable var editor: NoteEditor
    /// In the right sidebar, where the note is the Scratchpad and keeps its name: how much of the top a pinned heading takes (`pinnedHeading`). The text starts below it (less the room
    /// the text view leaves above its first line itself), in line with the heading (`columnTextInset`), with no name above it to edit.
    var columnTopInset: CGFloat?

    var body: some View {
        EditorTextView(editor: editor, header: AnyView(header), textInset: columnTopInset == nil ? EditorNSTextView.textInset : Self.columnTextInset, topInset: columnTopInset.map { $0 - EditorNSTextView.headerGap } ?? WindowLayout.topStripHeight)      // the same text view for every note
        .overlay {
            switch editor.status {
            case .loading:
                ProgressView()
            case .failed:
                UnreadableNoteView()
                    .background(.background)
            case .ready, .readOnly:
                EmptyView()
            }
        }
        .task(id: record) { await editor.diskMayHaveChanged(indexHolds: record?.stamp) }   // the index saw the file change
        .noteSessionAlerts(editor.file)
    }

    /// In the right sidebar the text is in line with the title and as far from the right edge as the title is from the left: the column's own inset.
    private static let columnTextInset = RightSidebarView.contentInset - PreviewFragment.linePadding

    private var record: NoteRecord? { store.index.notesByID[editor.noteID] }

    @ViewBuilder private var header: some View {
        if columnTopInset != nil {
            Color.clear.frame(height: 0)      // nothing above the text (an empty view would take all the room it is offered)
        } else {
            titleHeader
        }
    }

    private var titleHeader: some View {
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
        .padding(.horizontal, PreviewFragment.textLeading)   // in line with the text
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

    @Environment(VaultStore.self) private var store
    /// The note the controls act on, if there is one.
    let editor: NoteEditor?

    var body: some View {
        HStack(spacing: 0) {
            if let editor, !store.isScratchpad(editor.noteID) { FormatBar(editor: editor) }      // the Scratchpad has none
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
            HeaderIconMenu(title: "Headings", systemImage: "textformat.size", isOn: f.heading != nil) {
                Toggle("Body", isOn: Binding(get: { f.isBody }, set: { _ in editor.formatting.toggle(.body) }))
                HeadingLevelItems(editor: editor)
            }
            ForEach(FormatAction.emphasis, id: \.self) { action in toggle(action, f) }
            separator
            ForEach(FormatAction.blocks, id: \.self) { action in toggle(action, f) }
            toggle(.code, f)
            separator
            toggle(.codeBlock, f)
            button("Table", "tablecells") { $0.insertTable() }
        }
        .disabled(editor.status != .ready || editor.formatting.inTitle)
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
