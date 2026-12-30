import AppKit
import UniformTypeIdentifiers

/// Exporting a note as a PDF on the Mac, from the File menu, the text's menu and a note's menu in the list: a save panel asks where to keep it (`WorkspaceCore.noteToExport`).
extension WorkspaceStore {
    func exportPDF(of id: String) {
        guard let note = noteToExport(id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = note.fileName
        panel.canCreateDirectories = true
        Task { @MainActor in
            let response = if let window = NSApp.keyWindow { await panel.beginSheetModal(for: window) } else { await panel.begin() }
            guard response == .OK, let destination = panel.url, let data = await pdf(of: note) else { return }
            do { try data.write(to: destination, options: .atomic) } catch { addNotice("“\(note.title)” could not be saved: \(error.localizedDescription)") }
        }
    }
}
