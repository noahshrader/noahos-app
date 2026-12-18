import AppKit
import UniformTypeIdentifiers

/// Where a note's embedded files are.
struct EmbedSource {
    let root: URL
    /// What an embed names, or `nil` if it is no file (`![[Another Note]]` is a note).
    let locate: @MainActor (EmbedRef) -> EmbedResolution?
    /// Files were added to the vault: it is looked at again.
    let filesAdded: @MainActor () -> Void
}

/// How a file embedded in a note looks in it: the picture itself, or, for a file that is not a picture (or that cannot be shown),
/// a card with its icon and name. Made by `LivePreviewStyler` for a line that holds nothing but the embed, and drawn by
/// `PreviewFragment` in the room the line leaves above its text.
final class EmbedLook {
    enum Content { case picture, file(detail: String), notice(String) }

    /// The file, if there is one: a double click opens it.
    let url: URL?
    let name: String
    let content: Content
    /// As drawn, in points.
    let size: CGSize
    private let typography: Typography
    /// The picture, once it is decoded.
    private var image: CGImage?
    private lazy var icon: NSImage = {
        if let url { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) ?? NSImage()
    }()

    private static let corner: CGFloat = 6
    /// A card's room: beside its icon and between the icon and the words, above and below the icon, between its two lines of words.
    private static let cardPadding: CGFloat = 10, cardInset: CGFloat = 8, cardLineGap: CGFloat = 2

    private init(url: URL?, name: String, content: Content, size: CGSize, typography: Typography) {
        self.url = url; self.name = name; self.content = content; self.size = size; self.typography = typography
    }

    /// The look of the file `resolution` names, in a column `width` wide. `redraw` is called when a picture arrives.
    @MainActor static func make(_ resolution: EmbedResolution, name: String, root: URL, askedWidth: Int?, columnWidth width: CGFloat,
                                typography: Typography, redraw: @escaping () -> Void) -> EmbedLook {
        let card = CGSize(width: min(width, 360), height: typography.embedCardHeight)
        func notice(_ text: String, url: URL? = nil) -> EmbedLook { EmbedLook(url: url, name: name, content: .notice(text), size: card, typography: typography) }
        switch resolution {
        case .missing: return notice("Not found in the vault")
        case .ambiguous: return notice("More than one file has this name")
        case .found(let path):
            let url = root.appendingPathComponent(path), shown = (path as NSString).lastPathComponent
            if ICloudFile.isDataless(url) { return notice("Not downloaded from iCloud yet", url: url) }
            guard EmbedFinder.isImage(path) else {
                let kind = UTType(filenameExtension: url.pathExtension)?.localizedDescription ?? "File"
                let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
                return EmbedLook(url: url, name: shown, content: .file(detail: [kind, bytes].compactMap { $0 }.joined(separator: " · ")), size: card, typography: typography)
            }
            guard let pixels = EmbedPictures.shared.pixelSize(of: url) else { return notice("This picture cannot be shown", url: url) }
            var w = min(CGFloat(askedWidth ?? Int(pixels.width)), width)
            var h = w * pixels.height / pixels.width
            if h > typography.embedMaxHeight { h = typography.embedMaxHeight; w = h * pixels.width / pixels.height }
            let look = EmbedLook(url: url, name: shown, content: .picture, size: CGSize(width: w.rounded(), height: h.rounded()), typography: typography)
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            look.image = EmbedPictures.shared.picture(at: url, pixels: Int(max(w, h) * scale)) { [weak look] image in
                guard let look, let image else { return }
                look.image = image
                redraw()
            }
            return look
        }
    }

    /// Draws the look with its top left at `origin`, in a flipped graphics context; selected, with a ring round it.
    func draw(at origin: CGPoint, isSelected: Bool) {
        let rect = CGRect(origin: origin, size: size)
        let shape = NSBezierPath(roundedRect: rect, xRadius: Self.corner, yRadius: Self.corner)
        switch content {
        case .picture:
            if let image {
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                NSImage(cgImage: image, size: size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
                NSGraphicsContext.restoreGraphicsState()
            } else {
                NSColor.quaternaryLabelColor.setFill()
                shape.fill()
            }
        case .file(let detail): drawCard(shape, in: rect, title: name, detail: detail)
        case .notice(let text): drawCard(shape, in: rect, title: name, detail: text)
        }
        let width: CGFloat = isSelected ? 3 : 0.5
        (isSelected ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        let outline = NSBezierPath(roundedRect: rect.insetBy(dx: width / 2, dy: width / 2), xRadius: Self.corner, yRadius: Self.corner)
        outline.lineWidth = width
        outline.stroke()
    }

    private func drawCard(_ shape: NSBezierPath, in rect: CGRect, title: String, detail: String) {
        NSColor.labelColor.withAlphaComponent(0.04).setFill()
        shape.fill()
        let pad = Self.cardPadding, inset = Self.cardInset, side = rect.height - 2 * inset
        icon.draw(in: CGRect(x: rect.minX + pad, y: rect.minY + inset, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let left = rect.minX + pad + side + pad, room = rect.maxX - left - pad
        let main = NSMutableParagraphStyle(); main.lineBreakMode = .byTruncatingMiddle
        let titleText = NSAttributedString(string: title, attributes: [.font: typography.platformFont(.listTitle), .foregroundColor: NSColor.labelColor, .paragraphStyle: main])
        let detailText = NSAttributedString(string: detail, attributes: [.font: typography.platformFont(.listDetail), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: main])
        let titleHeight = titleText.size().height, detailHeight = detailText.size().height
        let top = rect.midY - (titleHeight + Self.cardLineGap + detailHeight) / 2
        titleText.draw(with: CGRect(x: left, y: top, width: room, height: titleHeight), options: [.usesLineFragmentOrigin])
        detailText.draw(with: CGRect(x: left, y: top + titleHeight + Self.cardLineGap, width: room, height: detailHeight), options: [.usesLineFragmentOrigin])
    }
}
