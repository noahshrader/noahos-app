#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers

/// Where a note's embedded files are.
struct EmbedSource {
    let root: URL
    /// What an embed names, or `nil` if it is no file (`![[Another Note]]` is a note).
    let locate: @MainActor (EmbedRef) -> EmbedResolution?
    /// Files were added to the workspace: it is looked at again.
    var filesAdded: @MainActor () -> Void = {}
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
    private lazy var icon: PlatformImage = {
        if let url { return PlatformImage.icon(forFile: url) }
        return PlatformImage.symbol("exclamationmark.triangle", pointSize: typography.embedCardHeight / 2, colors: [Palette.secondaryLabel], description: "Not shown") ?? PlatformImage()
    }()

    private static let corner = Radius.small
    /// A card's room: beside its icon and between the icon and the words, above and below the icon, between its two lines of words.
    private static let cardPadding: CGFloat = 10, cardInset: CGFloat = 8, cardLineGap: CGFloat = 2

    private init(url: URL?, name: String, content: Content, size: CGSize, typography: Typography) {
        self.url = url; self.name = name; self.content = content; self.size = size; self.typography = typography
    }

    /// The look of the file `resolution` names, in a column `width` wide, on a display of `displayScale` pixels to the point. `redraw` is called when a picture arrives.
    @MainActor static func make(_ resolution: EmbedResolution, name: String, root: URL, askedWidth: Int?, columnWidth width: CGFloat,
                                displayScale: CGFloat, typography: Typography, redraw: @escaping () -> Void) -> EmbedLook {
        let card = CGSize(width: min(width, 360), height: typography.embedCardHeight)
        func notice(_ text: String, url: URL? = nil) -> EmbedLook { EmbedLook(url: url, name: name, content: .notice(text), size: card, typography: typography) }
        switch resolution {
        case .missing: return notice("Not found in the workspace")
        case .ambiguous: return notice("More than one file has this name")
        case .found(let path):
            let url = root.appendingPathComponent(path), shown = FolderPath.name(of: path)
            switch ICloudFile.availability(of: url) {
            case .local: break
            case nil: return notice("Not found in the workspace")         // it was there when the workspace was read
            case .notDownloaded, .downloading: return notice("Not downloaded from iCloud yet", url: url)
            }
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
            look.image = EmbedPictures.shared.picture(at: url, pixels: Int(max(w, h) * displayScale)) { [weak look] image in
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
        let shape = PlatformPath.rounded(rect, radius: Self.corner)
        switch content {
        case .picture:
            if let image {
                preservingGraphicsState {
                    shape.addClip()
                    PlatformImage.picture(image, size: size).draw(filling: rect, smooth: true)
                }
            } else {
                Palette.quaternaryLabel.setFill()
                shape.fill()
            }
        case .file(let detail): drawCard(shape, in: rect, title: name, detail: detail)
        case .notice(let text): drawCard(shape, in: rect, title: name, detail: text)
        }
        let width: CGFloat = isSelected ? 3 : 0.5
        (isSelected ? Palette.accent : Palette.separator).setStroke()
        let outline = PlatformPath.rounded(rect.insetBy(dx: width / 2, dy: width / 2), radius: Self.corner)
        outline.lineWidth = width
        outline.stroke()
    }

    private func drawCard(_ shape: PlatformPath, in rect: CGRect, title: String, detail: String) {
        Palette.label.withAlphaComponent(Palette.Fill.faint).setFill()
        shape.fill()
        let pad = Self.cardPadding, inset = Self.cardInset, side = rect.height - 2 * inset
        icon.draw(filling: CGRect(x: rect.minX + pad, y: rect.minY + inset, width: side, height: side))
        let left = rect.minX + pad + side + pad, room = rect.maxX - left - pad
        let main = NSMutableParagraphStyle(); main.lineBreakMode = .byTruncatingMiddle
        let titleText = NSAttributedString(string: title, attributes: [.font: typography.platformFont(.listTitle), .foregroundColor: Palette.label, .paragraphStyle: main])
        let detailText = NSAttributedString(string: detail, attributes: [.font: typography.platformFont(.listDetail), .foregroundColor: Palette.secondaryLabel, .paragraphStyle: main])
        let titleHeight = titleText.size().height, detailHeight = detailText.size().height
        let top = rect.midY - (titleHeight + Self.cardLineGap + detailHeight) / 2
        titleText.draw(with: CGRect(x: left, y: top, width: room, height: titleHeight), options: [.usesLineFragmentOrigin], context: nil)
        detailText.draw(with: CGRect(x: left, y: top + titleHeight + Self.cardLineGap, width: room, height: detailHeight), options: [.usesLineFragmentOrigin], context: nil)
    }
}
