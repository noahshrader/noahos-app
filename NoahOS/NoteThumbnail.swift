import SwiftUI
import ImageIO

/// Decodes small previews of a note's picture off the main thread and keeps the recent ones. A picture that is an iCloud
/// placeholder is not read (that would download it): its note simply has no thumbnail until the file is on this Mac.
actor ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 600; return c }()

    func thumbnail(at url: URL, pixels: Int) -> CGImage? {
        guard !VaultIndexer.isDataless(url) else { return nil }
        // the file's date is part of the key, so a picture that was replaced is read again
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(modified)|\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        guard let image = Self.decode(url, pixels: pixels) else { return nil }
        cache.setObject(Box(image), forKey: key)
        return image
    }

    /// The picture at `url`, no more than `pixels` along its longer side.
    nonisolated static func decode(_ url: URL, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,       // not the (often tiny or missing) embedded preview
            kCGImageSourceCreateThumbnailWithTransform: true,         // honour the camera's rotation
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// The square picture at the trailing edge of a note's row: the note's first image, cropped to fill, like Apple Notes.
struct NoteThumbnail: View {
    static let side: CGFloat = 44

    @Environment(VaultStore.self) private var store
    let attachment: String           // vault-relative path of the picture
    @State private var state = LoadState.loading

    private enum LoadState { case loading, loaded(CGImage), failed }

    var body: some View {
        picture
            .task(id: attachment) { await load() }     // outside the states, so a picture that failed is tried again when the note's picture changes
    }

    @ViewBuilder private var picture: some View {
        switch state {
        case .failed:
            Color.clear.frame(width: 0, height: 0)      // nothing to show: the row's text takes the room
        case .loading:
            frame(Color.secondary.opacity(0.12))
        case .loaded(let image):
            frame(Image(decorative: image, scale: 2).resizable().scaledToFill())
        }
    }

    private func frame(_ content: some View) -> some View {
        content
            .frame(width: Self.side, height: Self.side)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    private func load() async {
        guard let root = store.vaultURL else { state = .failed; return }
        let url = root.appendingPathComponent(attachment)
        if let image = await ThumbnailLoader.shared.thumbnail(at: url, pixels: Int(Self.side) * 4) { state = .loaded(image) } else { state = .failed }
    }
}
