import AppKit
import ImageIO

/// The pictures embedded in a note, for the editor to draw: how big each is, which a line needs before it is laid out, and its
/// pixels, decoded off the main thread and kept while there is room. A picture that is still an iCloud placeholder is never read,
/// since that would download it.
@MainActor final class EmbedPictures {
    static let shared = EmbedPictures()

    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.totalCostLimit = 256 << 20; return c }()   // bytes of pixels
    private var sizes: [String: CGSize] = [:]
    private var waiting: [String: [(CGImage?) -> Void]] = [:]

    /// The file's path and date, so a picture that was replaced is read again.
    private func stamp(_ url: URL) -> String {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(modified)"
    }

    static func isPlaceholder(_ url: URL) -> Bool { VaultIndexer.isDataless(url) }

    /// The picture's size in pixels, as it is meant to be seen (turned if the camera was). `nil` if it cannot be read.
    func pixelSize(of url: URL) -> CGSize? {
        let key = stamp(url)
        if let known = sizes[key] { return known }
        guard !Self.isPlaceholder(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double, let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        let turned = ((properties[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5   // the orientations that put the sides the other way round
        let size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        sizes[key] = size
        return size
    }

    /// The picture at `url` decoded to no more than `pixels` along its longer side (rounded up to a step, so that a window being
    /// resized does not decode it again at every width). Returns it if it is kept already; if not, starts decoding it and calls
    /// `then` on the main thread when it is done (with `nil` if it cannot be).
    func picture(at url: URL, pixels: Int, then: @escaping (CGImage?) -> Void) -> CGImage? {
        let step = 256, pixels = (pixels + step - 1) / step * step
        let key = "\(stamp(url))|\(pixels)"
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        let alreadyLoading = waiting[key] != nil
        waiting[key, default: []].append(then)
        guard !alreadyLoading else { return nil }
        Task {
            let image = await Task.detached(priority: .userInitiated) { ThumbnailLoader.decode(url, pixels: pixels) }.value
            if let image { cache.setObject(Box(image), forKey: key as NSString, cost: image.bytesPerRow * image.height) }
            for done in waiting.removeValue(forKey: key) ?? [] { done(image) }
        }
        return nil
    }
}
