import AppKit
import UniformTypeIdentifiers

/// Files that are dropped on a note or pasted into it, which are to be brought into the note and not written in it as text:
/// files on disk (Finder), files that their sender makes when asked (Photos, Mail, a browser), and a picture with no file
/// (a screenshot, a copied image).
struct IncomingFiles {
    private enum Kind {
        case files([URL])
        case promised([NSFilePromiseReceiver])
        case picture(NSImage)
    }
    private let kind: Kind

    /// What a pasteboard holds, if it holds files: those win over any text that comes with them (the file's name or its
    /// path). A picture counts only when there is no text, so that text copied from a page is pasted as text.
    init?(_ board: NSPasteboard) {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            kind = .files(urls)
        } else if let receivers = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !receivers.isEmpty {
            kind = .promised(receivers)
        } else if board.string(forType: .string) == nil, let image = board.readObjects(forClasses: [NSImage.self])?.first as? NSImage {
            kind = .picture(image)
        } else {
            return nil
        }
    }

    /// Gets the files, in a folder of their own for those that are made for this (the caller removes it). Promised files arrive
    /// as their senders make them, so this must be called while the drop is being performed.
    func receive(into folder: URL, then done: @escaping @MainActor ([URL]) -> Void) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch kind {
        case .files(let urls):
            Task { @MainActor in done(urls) }
        case .promised(let receivers):
            var received: [URL] = []   // the answers come on the main queue, one at a time
            let group = DispatchGroup()
            for receiver in receivers {
                group.enter()
                receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                    if error == nil { received.append(url) }
                    group.leave()
                }
            }
            group.notify(queue: .main) { MainActor.assumeIsolated { done(received) } }
        case .picture(let image):
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyyMMddHHmmss"
            let file = folder.appendingPathComponent("Pasted image \(stamp.string(from: Date())).png")
            if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]), (try? png.write(to: file)) != nil {
                Task { @MainActor in done([file]) }
            } else {
                Task { @MainActor in done([]) }
            }
        }
    }

    /// Where the files that are made for a drop or a paste go until they are in the workspace.
    static func scratchFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("NoahOS-incoming-\(UUID().uuidString)")
    }
}
