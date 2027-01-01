import SwiftUI

/// Decodes small previews of a note's picture off the main thread and keeps them, the recent ones in memory and all of them on disk
/// (`ThumbnailCache`), so a launch does not decode the pictures again. A picture that is an iCloud placeholder is not read (that would
/// download it): its note shows the preview kept from when it was on this device, or none.
actor ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    /// Held by what they take in memory, not by how many: a row's picture is about 120 KB decoded, and a list shows a few dozen at most.
    private let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.totalCostLimit = 16 * 1024 * 1024; return c }()

    private init() { Task.detached(priority: .background) { ThumbnailCache.prune() } }

    /// Nil too when the task that asked was cancelled (its row has scrolled away) before its turn came: the decodes are one at a time, and a quick flick through
    /// a long list would otherwise have each picture it passed decoded, one after another, for nothing.
    func thumbnail(at url: URL, pixels: Int) -> CGImage? {
        // the file's date is part of the key, so a picture that was replaced is read again
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = ThumbnailCache.key(path: url.path, modified: modified, pixels: pixels)
        if let hit = cache.object(forKey: key as NSString) { return hit.image }
        guard !Task.isCancelled else { return nil }
        if let kept = ThumbnailCache.image(forKey: key) { remember(kept, forKey: key); return kept }
        guard !Task.isCancelled, !ICloudFile.isDataless(url), let image = PictureDecoder.decode(url, pixels: pixels) else { return nil }
        remember(image, forKey: key)
        ThumbnailCache.store(image, forKey: key)
        return image
    }

    private func remember(_ image: CGImage, forKey key: String) {
        cache.setObject(Box(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
    }
}

/// The square picture at the trailing edge of a note's row: the note's first image, cropped to fill, like Apple Notes.
struct NoteThumbnail: View {
    static let side: CGFloat = 44

    let url: URL                     // the picture's file
    @State private var state = LoadState.loading

    private enum LoadState { case loading, loaded(CGImage), failed }

    var body: some View {
        picture
            .task(id: url) { await load() }     // outside the states, so a picture that failed is tried again when the note's picture changes
    }

    @ViewBuilder private var picture: some View {
        switch state {
        case .failed:
            Color.clear.frame(width: 0, height: 0)      // nothing to show: the row's text takes the room
        case .loading:
            frame(Color(Palette.Fill.muted))
        case .loaded(let image):
            frame(Image(decorative: image, scale: 2).resizable().scaledToFill())
        }
    }

    private func frame(_ content: some View) -> some View {
        content
            .frame(width: Self.side, height: Self.side)
            .clipShape(RoundedRectangle(radius: Radius.small))
            .overlay(RoundedRectangle(radius: Radius.small).strokeBorder(Color(Palette.Line.border), lineWidth: Palette.Line.width))
            .accessibilityHidden(true)
    }

    private func load() async {
        let image = await ThumbnailLoader.shared.thumbnail(at: url, pixels: Int(Self.side) * 4)
        guard !Task.isCancelled else { return }      // the row went away, or has another picture now: not a failure
        state = image.map(LoadState.loaded) ?? .failed
    }
}
