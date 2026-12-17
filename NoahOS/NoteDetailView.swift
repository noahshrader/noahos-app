import SwiftUI
import QuickLookThumbnailing
import UniformTypeIdentifiers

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
    @AppStorage("showInspector") private var showInspector = false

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
        .inspector(isPresented: $showInspector) {
            NoteInspector(noteID: editor.noteID, embeds: editor.embeds)
                .inspectorColumnWidth(min: 220, ideal: 260, max: 360)
        }
        .toolbar {
            ToolbarItem {
                Menu { FormatMenu(editor: editor) } label: { Label("Format", systemImage: "textformat") }
                    .help("Format text")
                    .disabled(editor.status != .ready)
            }
            ToolbarItem {
                Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "info.circle") }
                    .help("Show backlinks and attachments")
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

// MARK: Inspector

/// What surrounds the open note: the notes that link to it, and the files embedded in it.
struct NoteInspector: View {
    @Environment(VaultStore.self) private var store
    let noteID: String
    let embeds: [ResolvedEmbed]

    var body: some View {
        let backlinks = store.index.backlinks[noteID] ?? []
        List {
            Section("Backlinks") {
                if backlinks.isEmpty {
                    Text("No notes link here").foregroundStyle(.secondary)
                }
                ForEach(backlinks, id: \.self) { id in
                    Button { store.open(noteID: id) } label: {
                        VStack(alignment: .leading) {
                            Text(store.index.notesByID[id]?.title ?? id).lineLimit(1)
                            if let folder = store.index.notesByID[id]?.folder, !folder.isEmpty {
                                Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("Attachments") {
                if embeds.isEmpty { Text("None").foregroundStyle(.secondary) }
                ForEach(embeds) { embed in attachment(embed) }
            }
        }
    }

    @ViewBuilder private func attachment(_ embed: ResolvedEmbed) -> some View {
        switch embed.resolution {
        case .found(let rel):
            if let root = store.vaultURL {
                let url = root.appendingPathComponent(rel)
                Button { AttachmentOpener.open(url) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Thumbnail(url: url)
                        Text(url.lastPathComponent).font(.caption).lineLimit(2)
                    }
                }
                .buttonStyle(.plain)
            }
        case .ambiguous(let paths):
            unresolved(embed.ref.raw, "\(paths.count) files share this name", icon: "questionmark.circle")
        case .missing:
            unresolved(embed.ref.raw, "Not found in the vault", icon: "exclamationmark.triangle")
        }
    }

    private func unresolved(_ name: String, _ reason: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(name).lineLimit(1)
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: icon) }
    }
}

struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().frame(height: 48) }
        }
        .frame(maxWidth: .infinity, maxHeight: 200, alignment: .leading)
        .task(id: url) {
            let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 240, height: 200), scale: 2, representationTypes: .thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { image = rep.nsImage }
        }
    }
}
