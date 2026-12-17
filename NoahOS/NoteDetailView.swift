import SwiftUI

struct NoteDetailView: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let editor = store.editor {
            EditorScreen(editor: editor)
        } else {
            ContentUnavailableView("No Note Selected", systemImage: "note.text")
        }
    }
}

private struct EditorScreen: View {
    @Environment(VaultStore.self) private var store
    @Bindable var editor: NoteEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            EditorTextView(editor: editor)      // the same text view for every note
        }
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
        .task(id: store.selectedNote) { await editor.diskMayHaveChanged() }   // the index saw the file change
        .alert(conflictTitle, isPresented: Binding(get: { editor.conflict != nil }, set: { if !$0 { editor.conflict = nil } }), presenting: editor.conflict) { conflict in
            switch conflict {
            case .changedOnDisk(let onDisk):
                Button("Keep My Version") { Task { await editor.keepMine(overwriting: onDisk) } }
                Button("Save Mine as a Copy") { Task { await editor.saveMineAsCopy() } }
                Button("Use Version on Disk", role: .destructive) { Task { await editor.useDiskVersion() } }
                Button("Cancel", role: .cancel) {}
            case .deletedOnDisk:
                Button("Save Mine as a Copy") { Task { await editor.saveMineAsCopy() } }
                Button("Cancel", role: .cancel) {}
            }
        } message: { conflict in
            switch conflict {
            case .changedOnDisk: Text("Something else changed this note after you opened it. Nothing has been overwritten. Choose which version to keep.")
            case .deletedOnDisk: Text("This note was deleted or moved after you opened it. Your edits are still here; you can save them as a new note.")
            }
        }
        .alert("Couldn't Save", isPresented: Binding(get: { editor.errorMessage != nil }, set: { if !$0 { editor.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(editor.errorMessage ?? "") }
    }

    private var conflictTitle: String {
        if case .deletedOnDisk? = editor.conflict { return "This Note Is Gone" }
        return "This Note Changed on Disk"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.bold()).lineLimit(2)
            if !folder.isEmpty { Text(folder).font(.caption).foregroundStyle(.secondary) }
            if case .readOnly(let why) = editor.status {
                Label(why, systemImage: "lock").font(.caption).foregroundStyle(.secondary)
            } else if editor.changedOnDisk {
                Label("This note changed on disk. Saving will ask which version to keep.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .textSelection(.enabled)
    }

    private var title: String { editor.url.deletingPathExtension().lastPathComponent }
    private var folder: String { (editor.noteID as NSString).deletingLastPathComponent }
}

/// The Format menu, at the trailing end of the window's top strip while a note is open.
struct FormatButton: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        if let editor = store.editor {
            Menu { FormatMenu(editor: editor) } label: { HeaderIcon(systemImage: "textformat") }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Format text")
                .disabled(editor.status != .ready)
        }
    }
}
