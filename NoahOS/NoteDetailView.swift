import SwiftUI
import QuickLookThumbnailing
import UniformTypeIdentifiers

struct LoadedNote {
    let text: String
    let embeds: [ResolvedEmbed]
}

struct NoteDetailView: View {
    @Environment(VaultStore.self) private var store
    @State private var loaded: LoadedNote?
    @State private var loadedID: String?
    @State private var failed = false
    @AppStorage("showAttachments") private var showAttachments = false

    var body: some View {
        Group {
            if let note = store.selectedNote {
                ZStack {
                    if let loaded {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title).font(.title2.bold()).lineLimit(2)
                                if !note.folder.isEmpty { Text(note.folder).font(.caption).foregroundStyle(.secondary) }
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 8)
                            .textSelection(.enabled)
                            SourceTextView(text: loaded.text, identity: note.id)
                        }
                    } else if failed {
                        ContentUnavailableView("Can't Read This Note", systemImage: "exclamationmark.triangle",
                                               description: Text(note.contentSkipped ? "The file is stored in iCloud and has not been downloaded." : "The file could not be read."))
                    } else {
                        ProgressView()
                    }
                }
                .task(id: LoadKey(id: note.id, modified: note.modified)) { await load(note) }
                .inspector(isPresented: $showAttachments) {
                    AttachmentsInspector(embeds: loaded?.embeds ?? [])
                        .inspectorColumnWidth(min: 220, ideal: 260, max: 360)
                }
                .toolbar {
                    ToolbarItem {
                        Button { showAttachments.toggle() } label: { Label("Attachments", systemImage: "paperclip") }
                            .help("Show attachments embedded in this note")
                            .disabled((loaded?.embeds.isEmpty ?? true))
                    }
                }
            } else {
                ContentUnavailableView("No Note Selected", systemImage: "note.text")
            }
        }
    }

    private struct LoadKey: Hashable { let id: String; let modified: Date }

    private func load(_ note: NoteRecord) async {
        guard let root = store.vaultURL else { return }
        let index = store.index
        if loadedID != note.id { loaded = nil }   // same note re-read after an on-disk change: keep what is shown (and the scroll position)
        failed = false
        let result: LoadedNote? = await Task.detached(priority: .userInitiated) {
            guard let data = NoteReader.read(root.appendingPathComponent(note.id)) else { return nil }
            // Display only: invalid UTF-8 would show replacement characters here. The file itself is never rewritten.
            let text = String(decoding: data, as: UTF8.self)
            let embeds = EmbedFinder.find(in: text, vaultExtensions: index.attachmentExtensions).map {
                ResolvedEmbed(ref: $0, resolution: EmbedResolver.resolve($0, noteFolder: note.folder, index: index))
            }
            return LoadedNote(text: text, embeds: embeds)
        }.value
        guard !Task.isCancelled else { return }
        if let result { loaded = result; loadedID = note.id } else { failed = true }
    }
}

// MARK: Attachments (standard inspector, system thumbnails)

struct AttachmentsInspector: View {
    @Environment(VaultStore.self) private var store
    let embeds: [ResolvedEmbed]

    var body: some View {
        List(embeds) { embed in
            switch embed.resolution {
            case .found(let rel):
                if let root = store.vaultURL {
                    let url = root.appendingPathComponent(rel)
                    Button { open(url) } label: {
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
        .navigationTitle("Attachments")
    }

    /// Opens what the system can preview (images, PDFs, media, text). Anything else, such as a script or app, is only
    /// revealed in Finder: embedding a link to an executable must never run it.
    private func open(_ url: URL) {
        let safe: [UTType] = [.image, .pdf, .movie, .audio, .text]
        if let type = UTType(filenameExtension: url.pathExtension), safe.contains(where: type.conforms(to:)) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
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
