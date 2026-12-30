import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The small pictures shown in the note list, kept on disk between launches so that they are not decoded from the full-size file each
/// time (a photo can take a moment to decode, and a picture that has been moved out of this device by iCloud cannot be read at all).
/// Kept in the app's own caches, never in the workspace; a picture that cannot be read back is as if it had not been kept. A file is named
/// for the picture it came from (its path, its date and the size asked for), so a picture that was replaced is not found under the old one.
nonisolated enum ThumbnailCache {
    static let defaultDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Thumbnails")
    /// A picture not used for this long is forgotten (it is made again if it is asked for).
    static let lifetime: TimeInterval = 60 * 60 * 24 * 90
    private static let renewal: TimeInterval = 60 * 60 * 24

    static func key(path: String, modified: TimeInterval, pixels: Int) -> String {
        DiskState.hash(Data("\(path)|\(modified)|\(pixels)".utf8))
    }

    static func image(forKey key: String, in directory: URL = defaultDirectory) -> CGImage? {
        let file = file(forKey: key, in: directory)
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        keep(file)
        return image
    }

    /// Keeps the picture. A picture with transparency is kept as PNG, any other as JPEG, which is a fifth of the size.
    static func store(_ image: CGImage, forKey key: String, in directory: URL = defaultDirectory) {
        let opaque = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let file = file(forKey: key, in: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, (opaque ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    /// Forgets the pictures that have not been used for `lifetime`.
    static func prune(in directory: URL = defaultDirectory, now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            guard let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(used) > lifetime else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// A picture that is used is not forgotten: its date is renewed, but only when it has got old enough to matter, so that a launch
    /// does not write to every picture it shows.
    private static func keep(_ file: URL, now: Date = Date()) {
        guard let used = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(used) > renewal else { return }
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    }

    private static func file(forKey key: String, in directory: URL) -> URL { directory.appendingPathComponent(key) }
}
