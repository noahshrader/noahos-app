import Foundation

/// Exporting a note as a PDF (`NotePDF`), the part both apps share: which text is exported and what the person is told when it cannot be. Where the PDF goes is
/// each app's (the Mac's save panel, `WorkspaceStore.exportPDF`; the phone's share sheet, `PhoneWorkspace.exportPDF`).
extension WorkspaceCore {
    /// The note `id` as it is to be exported: what is typed in it where it is open (so an edit not yet saved is in the PDF), else what the workspace holds, else the file.
    /// Nil, and the person told, if its text is not on the device (a note still in iCloud is not downloaded for this).
    func noteToExport(_ id: String) -> NotePDF.Note? {
        guard let root = workspaceURL else { return nil }
        let title = NotePath.title(of: id), file = root.appendingPathComponent(id)
        let text = openSessions(of: id).lazy.compactMap { $0.liveText() }.first ?? index.texts[id]
            ?? (ICloudFile.isDataless(file) ? nil : try? String(contentsOf: file, encoding: .utf8))
        guard let text else {
            addNotice(ICloudFile.isDataless(file) ? "“\(title)” is still in iCloud, so it cannot be exported yet. Open it, then try again."
                                                  : "“\(title)” could not be read, so it cannot be exported.")
            return nil
        }
        return NotePDF.Note(title: title, text: text, embeds: embedSource(forNoteIn: FolderPath.parent(of: id)))
    }

    /// The note as a PDF; nil, and the person told why, if it could not be made.
    func pdf(of note: NotePDF.Note) async -> Data? {
        do { return try await NotePDF.data(of: note) } catch {
            addNotice("“\(note.title)” could not be exported: \(error.localizedDescription)")
            return nil
        }
    }

    /// Where the embedded files of a note in `folder` are: found in the workspace's index, read from where the workspace is.
    func embedSource(forNoteIn folder: String) -> EmbedSource? {
        guard let root = workspaceURL else { return nil }
        return EmbedSource(root: root) { [weak self] ref in
            self.flatMap { EmbedResolver.locate(ref, noteFolder: folder, index: $0.index) }
        }
    }
}
