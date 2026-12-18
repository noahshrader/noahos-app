import SwiftUI

/// One note's text. Opening a note that is only in iCloud downloads it first and says so. Read-only for now.
struct NoteTextScreen: View {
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
                ScrollView { Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
            case .failed(let message):
                ContentUnavailableView("Could not open the note", systemImage: "exclamationmark.icloud", description: Text(message))
            }
        }
        .navigationTitle(note.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: note.id) { await load() }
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
