import AppKit
import UniformTypeIdentifiers

enum AttachmentOpener {
    /// Opens what the system can preview (images, PDFs, media, text). Anything else, such as a script or app, is only
    /// revealed in Finder: a link to an executable must never run it.
    static func open(_ url: URL) {
        let safe: [UTType] = [.image, .pdf, .movie, .audio, .text]
        if let type = UTType(filenameExtension: url.pathExtension), safe.contains(where: type.conforms(to:)) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
