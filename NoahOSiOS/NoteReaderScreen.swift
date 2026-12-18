import SwiftUI

/// One note, read: styled as the Mac shows it, but not editable yet. Opening a note that is only in iCloud downloads it first and says
/// so. When the note changes on disk (another device, or iCloud) it is read again.
struct NoteReaderScreen: View {
    @Environment(PhoneVault.self) private var vault
    let note: NoteRecord
    @State private var phase = Phase.loading
    @State private var downloading = false

    private enum Phase { case loading, text(String), failed(String) }

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView(downloading ? "Downloading from iCloud…" : "Opening…")
            case .text(let text):
                ReaderTextView(title: note.title, text: text, embeds: vault.embedSource(forNoteIn: note.folder)) { vault.follow($0, from: note) }
                    .ignoresSafeArea()   // the text scrolls under the bars and the home indicator, as in Apple Notes
            case .failed(let message):
                ContentUnavailableView("Could not open the note", systemImage: "exclamationmark.icloud", description: Text(message))
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Version(note)) { await load() }
    }

    /// What identifies the note's bytes: a different one means the note is to be read again.
    private struct Version: Hashable {
        let id: String, modified: Date, byteCount: Int, isAway: Bool
        init(_ note: NoteRecord) { id = note.id; modified = note.modified; byteCount = note.byteCount; isAway = note.contentSkipped }
    }

    private func load() async {
        guard let root = vault.url else { return }
        let file = root.appendingPathComponent(note.id)
        do {
            let wasAway = ICloudFile.availability(of: file) != .local
            if wasAway {
                downloading = true
                try await ICloudFile.download(file)
            }
            // coordinated, which is what lets iCloud finish a download or hold off a half-written file
            guard let read = await Task.detached(operation: { NoteWriter.read(file) }).value else { throw CocoaError(.fileReadUnknown) }
            phase = .text(String(decoding: read.data, as: UTF8.self))
            if wasAway { vault.rescan() }      // it is on the device now: the list stops marking it
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
