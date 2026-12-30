import UIKit

/// Exporting a note as a PDF on the phone, from the note's menu on the screen that reads it and in a list: the share sheet offers the file, to keep it in Files, send it or
/// print it (`WorkspaceCore.noteToExport`).
extension PhoneWorkspace {
    func exportPDF(of id: String) {
        guard let note = noteToExport(id) else { return }
        Task { @MainActor in
            guard let data = await pdf(of: note) else { return }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NoahOS-export-\(UUID().uuidString)", isDirectory: true)
            let file = folder.appendingPathComponent(note.fileName)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            } catch {
                addNotice("“\(note.title)” could not be exported: \(error.localizedDescription)")
                return
            }
            share(file, removing: folder)
        }
    }

    /// The share sheet for `file`, over whatever is showing; the folder it was made in is removed when the sheet is done.
    private func share(_ file: URL, removing folder: URL) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { try? FileManager.default.removeItem(at: folder); return }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: folder) }
        if let popover = sheet.popoverPresentationController {      // on an iPad the sheet is a popover, from the middle of what is showing
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(sheet, animated: true)
    }
}
