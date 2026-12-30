import SwiftUI

/// A link drawn as a chip: a rounded, tinted capsule round the link's text with its site's icon before it (or, for a link to a note, a note's symbol), the text in the accent colour. The link's
/// Markdown is not shown (as for any link), a name of more than `PreviewInline.chipLimit` characters is cut and ends in an ellipsis, and, like inline code's box (`InlineCodeLook`), the room the chip has at each side of its text is a gap that its hidden markers carry, and the capsule and
/// the icon are drawn under and over the text by `PreviewFragment`, from this attribute on the link's text.
final class LinkChipLook: NSObject {
    static let key = NSAttributedString.Key("noahos.linkChip")

    /// What the icon is: the site's own, if the link is to one, else a symbol.
    enum Destination {
        case site(URL)
        case note
    }

    /// The measures of a chip whose text is set in `font`: they follow the text's size, so a link in a heading has a chip as big as the heading.
    final class Metrics {
        let padding: CGFloat, iconSide: CGFloat, gap: CGFloat
        /// The room before the text (the side, the icon and the gap after it) and after it (the side).
        let leadingRoom: CGFloat, trailingRoom: CGFloat
        /// The text's font with a hidden marker's first character (`[` before the text, `]` after it) stretched to be as wide as the room: that character is the gap. It is stretched, not made bigger,
        /// so that it does not change the height of its line.
        let leadingRoomFont: PlatformFont, trailingRoomFont: PlatformFont
        /// The room a cut name's ellipsis has, which the room after the text has as well (`cutTrailingRoomFont`: the closing marker's first character is as wide as both).
        let ellipsisWidth: CGFloat
        let cutTrailingRoomFont: PlatformFont

        init(font: PlatformFont) {
            ellipsisWidth = (Self.ellipsis as NSString).size(withAttributes: [.font: font]).width
            let size = font.pointSize
            padding = (size * 0.4).rounded(); iconSide = (size * 0.87).rounded(); gap = (size * 0.27).rounded()
            leadingRoom = padding + iconSide + gap; trailingRoom = padding
            leadingRoomFont = font.stretched(so: "[", is: leadingRoom)
            trailingRoomFont = font.stretched(so: "]", is: trailingRoom)
            cutTrailingRoomFont = font.stretched(so: "]", is: trailingRoom + ellipsisWidth)
        }

        static let ellipsis = "…"
    }

    let destination: Destination
    let metrics: Metrics
    /// Whether the end of the text is cut, and an ellipsis drawn in its place (`PreviewInline.elision`).
    let isCut: Bool
    init(_ destination: Destination, metrics: Metrics, isCut: Bool) { self.destination = destination; self.metrics = metrics; self.isCut = isCut; super.init() }

    /// The room the capsule has after the text, the ellipsis's included.
    var trailingRoom: CGFloat { metrics.trailingRoom + (isCut ? metrics.ellipsisWidth : 0) }

    /// The text's colour, and the tint of the capsule behind it.
    static var textColor: PlatformColor { Palette.accent }
    static var fill: PlatformColor { Palette.accent.withAlphaComponent(Palette.Fill.tint) }

    /// How a view draws text with a link in it when links are chips: what it did (`system`: the system's colour, underlined) but in the accent colour, with no underline.
    static func linkAppearance(over system: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var appearance = system
        appearance[.foregroundColor] = textColor
        appearance[.underlineStyle] = nil
        return appearance
    }

    /// The capsule of the text between `x0` and `x1` (the room at its sides included), on a line whose baseline is at `baseline`, the text set in `font`.
    func capsule(from x0: CGFloat, to x1: CGFloat, baseline: CGFloat, font: PlatformFont) -> CGRect {
        CGRect(x: x0, y: baseline - font.ascender - 1, width: x1 - x0, height: font.ascender - font.descender + 2)
    }

    func fill(_ capsule: CGRect) {
        Self.fill.setFill()
        PlatformPath.rounded(capsule, radius: capsule.height / 2).fill()
    }

    /// Draws the ellipsis of a cut name in the room before the capsule's room at its end.
    func drawEllipsis(in capsule: CGRect, baseline: CGFloat, font: PlatformFont) {
        let x = capsule.maxX - metrics.trailingRoom - metrics.ellipsisWidth
        (Metrics.ellipsis as NSString).draw(at: CGPoint(x: x, y: baseline - font.ascender), withAttributes: [.font: font, .foregroundColor: Self.textColor])
    }

    /// Draws the icon in the room at the capsule's start.
    func drawIcon(in capsule: CGRect) {
        let side = metrics.iconSide
        let rect = CGRect(x: capsule.minX + metrics.padding, y: capsule.midY - side / 2, width: side, height: side)
        if case .site(let link) = destination, let picture = LinkIconStore.shared.icon(for: link) {
            if Palette.isDarkAppearance {      // a dark mark (GitHub's) would not show on the dark page: it has a light tile
                PlatformColor.white.withAlphaComponent(0.9).setFill()
                PlatformPath.rounded(rect.insetBy(dx: -1, dy: -1), radius: 3).fill()
            }
            PlatformImage.picture(picture, size: rect.size).draw(filling: rect, smooth: true)
        } else {
            let symbol = destination.isNote ? Notes.symbol : "link"
            PlatformImage.symbol(symbol, pointSize: side * 0.9, weight: .semibold, colors: [Self.textColor], description: "Link")?.draw(centeredIn: rect)
        }
    }
}

private extension LinkChipLook.Destination {
    var isNote: Bool { if case .note = self { true } else { false } }
}

extension EnvironmentValues {
    /// Whether links in a note are drawn as chips; the window sets it from the workspace's settings.
    @Entry var showsLinkChips = false
}

private extension PlatformFont {
    /// This font made wider, in the same height, so that `character` is `width` wide.
    func stretched(so character: String, is width: CGFloat) -> PlatformFont {
        let natural = (character as NSString).size(withAttributes: [.font: self]).width
        guard natural > 0 else { return self }
        let factor = width / natural
        #if canImport(AppKit)
        return NSFont(descriptor: fontDescriptor.withMatrix(AffineTransform(m11: factor, m12: 0, m21: 0, m22: 1, tX: 0, tY: 0)), size: pointSize) ?? self
        #else
        return UIFont(descriptor: fontDescriptor.withMatrix(CGAffineTransform(scaleX: factor, y: 1)), size: pointSize)
        #endif
    }
}
