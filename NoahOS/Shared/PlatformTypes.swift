import CoreGraphics
import Foundation

// What the styling and drawing code shares between the Mac (AppKit) and the iPhone and iPad (UIKit): one name for each kind of
// object, and the few things that are spelled differently. Nothing here is a layer of its own: each is a thin function.

#if canImport(AppKit)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
typealias PlatformPath = NSBezierPath
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
typealias PlatformPath = UIBezierPath
#endif

enum PlatformApp {
    /// Posted when the app comes to the front, which is when what other apps and devices changed is looked at again.
    static var didBecomeActive: Notification.Name {
        #if canImport(AppKit)
        NSApplication.didBecomeActiveNotification
        #else
        UIApplication.didBecomeActiveNotification
        #endif
    }
}

/// The system colors the text uses, by role.
enum Palette {
    #if canImport(AppKit)
    static var label: PlatformColor { inked(.labelColor, 1) }
    static var secondaryLabel: PlatformColor { inked(.secondaryLabelColor, 0.6) }
    static var tertiaryLabel: PlatformColor { inked(.tertiaryLabelColor, 0.3) }
    static var separator: PlatformColor { .separatorColor }
    static var accent: PlatformColor { AccentTheme.choice.map(AccentTheme.color) ?? AccentTheme.system }
    /// What a note's text is on: the page.
    static var page: PlatformColor { .textBackgroundColor }
    #else
    static var label: PlatformColor { inked(.label, 1) }
    static var secondaryLabel: PlatformColor { inked(.secondaryLabel, 0.6) }
    static var tertiaryLabel: PlatformColor { inked(.tertiaryLabel, 0.3) }
    static var separator: PlatformColor { .separator }
    /// The app's accent: the Noah Shrader theme's colour, else the system blue (the app sets none), which is also the text views' caret and selection.
    static var accent: PlatformColor { AccentTheme.choice.map(AccentTheme.color) ?? AccentTheme.system }
    static var page: PlatformColor { .systemBackground }
    #endif
    /// The line of a frame or a divider that is not content (a card's outline, the panel's edges, the sidebar's rule): the system's separator, and, in the dark appearance, a fainter one (white at 6%; the
    /// system's is too pronounced round cards on the dark surfaces).
    static var hairline: PlatformColor {
        let soft = PlatformColor(white: 1, alpha: 0.06)
        #if canImport(AppKit)
        return PlatformColor(name: nil) { appearance in appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? soft : .separatorColor }
        #else
        return PlatformColor { $0.userInterfaceStyle == .dark ? soft : .separator }
        #endif
    }
    /// A link's colour, wherever one is drawn: the accent.
    static var link: PlatformColor { accent }
    #if canImport(AppKit)
    static var quaternaryLabel: PlatformColor { inked(.quaternaryLabelColor, 0.18) }
    #else
    static var quaternaryLabel: PlatformColor { inked(.quaternaryLabel, 0.18) }
    #endif
    /// The system's text colour `system`, or, in a theme that has an ink (`Theme.ink`), the ink at `strength` on the light page, and `system` on the dark.
    private static func inked(_ system: PlatformColor, _ strength: CGFloat) -> PlatformColor {
        guard let ink = AccentTheme.ink else { return system }
        let color = PlatformColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: strength)
        #if canImport(AppKit)
        return PlatformColor(name: nil) { appearance in appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? system : color }
        #else
        return PlatformColor { $0.userInterfaceStyle == .dark ? system : color }
        #endif
    }
    static var highlight: PlatformColor { PlatformColor.systemYellow.withAlphaComponent(0.35) }
    /// Whether what is being drawn is in a dark appearance.
    static var isDarkAppearance: Bool {
        #if canImport(AppKit)
        NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #else
        UITraitCollection.current.userInterfaceStyle == .dark
        #endif
    }
}

extension PlatformColor {
    /// 0 for a color that is not drawn (a hidden marker's).
    var alpha: CGFloat {
        #if canImport(AppKit)
        alphaComponent
        #else
        cgColor.alpha
        #endif
    }
}

extension PlatformFont {
    /// This font made bold and/or italic, in the same family and size.
    func with(bold: Bool = false, italic: Bool = false) -> PlatformFont {
        if let face = BrandFace.of(self) { return face.restyled(self, bold: bold, italic: italic) }      // a theme's face has its own bold and italic
        #if canImport(AppKit)
        var font = self
        if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
        #else
        var traits = fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        return fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: pointSize) } ?? self
        #endif
    }

    /// The same face at another size.
    func resized(to size: CGFloat) -> PlatformFont {
        #if canImport(AppKit)
        NSFont(descriptor: fontDescriptor, size: size) ?? self
        #else
        UIFont(descriptor: fontDescriptor, size: size)
        #endif
    }
}

extension PlatformPath {
    static func rounded(_ rect: CGRect, radius: CGFloat) -> PlatformPath {
        #if canImport(AppKit)
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        #else
        UIBezierPath(roundedRect: rect, cornerRadius: radius)
        #endif
    }

    /// A line between `a` and `b`, to be stroked.
    func addSegment(from a: CGPoint, to b: CGPoint) {
        #if canImport(AppKit)
        move(to: a); line(to: b)
        #else
        move(to: a); addLine(to: b)
        #endif
    }

    static func oval(in rect: CGRect) -> PlatformPath {
        #if canImport(AppKit)
        NSBezierPath(ovalIn: rect)
        #else
        UIBezierPath(ovalIn: rect)
        #endif
    }
}

extension PlatformImage {
    /// A system symbol at `pointSize`, in `colors` (one: monochrome; more: palette).
    static func symbol(_ name: String, pointSize: CGFloat, weight: Typography.Weight = .regular, colors: [PlatformColor], description: String) -> PlatformImage? {
        #if canImport(AppKit)
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight.platformWeight).applying(.init(paletteColors: colors))
        return NSImage(systemSymbolName: name, accessibilityDescription: description)?.withSymbolConfiguration(config)
        #else
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight.symbolWeight).applying(UIImage.SymbolConfiguration(paletteColors: colors))
        return UIImage(systemName: name, withConfiguration: config)
        #endif
    }

    /// A picture of the pixels `image` holds, shown `size` points big.
    static func picture(_ image: CGImage, size: CGSize) -> PlatformImage {
        #if canImport(AppKit)
        NSImage(cgImage: image, size: size)
        #else
        UIImage(cgImage: image)
        #endif
    }

    /// The icon the system shows for the file at `url`, or a generic document where the system has none to give.
    static func icon(forFile url: URL) -> PlatformImage {
        #if canImport(AppKit)
        NSWorkspace.shared.icon(forFile: url.path)
        #else
        PlatformImage.symbol("doc.fill", pointSize: 32, colors: [Palette.secondaryLabel], description: "File") ?? UIImage()
        #endif
    }

    /// Draws the image scaled to fill `rect`, upright in the current (flipped) graphics context; `smooth` for a photograph.
    func draw(filling rect: CGRect, smooth: Bool = false) {
        #if canImport(AppKit)
        draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: smooth ? [.interpolation: NSImageInterpolation.high] : nil)
        #else
        if smooth { currentCGContext?.interpolationQuality = .high }
        draw(in: rect)
        #endif
    }

    /// Draws the image at its own size, centred on `rect`, in the current graphics context (see `withDrawingContext`).
    func draw(centeredIn rect: CGRect) {
        let target = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        #if canImport(AppKit)
        draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #else
        draw(in: target)
        #endif
    }
}

/// The context drawing goes to now: the one `withDrawingContext` made current, or the one a text view is drawing into.
var currentCGContext: CGContext? {
    #if canImport(AppKit)
    NSGraphicsContext.current?.cgContext
    #else
    UIGraphicsGetCurrentContext()
    #endif
}

/// Runs `body` and then puts the graphics state (clip, colors, line width) back as it was.
func preservingGraphicsState(_ body: () -> Void) {
    #if canImport(AppKit)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    #else
    let context = UIGraphicsGetCurrentContext()
    context?.saveGState()
    defer { context?.restoreGState() }
    #endif
    body()
}

/// Runs `body` with `context` as the current graphics context, y pointing down as in the text, so that colors, paths and images
/// can draw themselves into what a text layout fragment was handed.
func withDrawingContext(_ context: CGContext, _ body: () -> Void) {
    #if canImport(AppKit)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    defer { NSGraphicsContext.restoreGraphicsState() }
    #else
    UIGraphicsPushContext(context)
    defer { UIGraphicsPopContext() }
    #endif
    body()
}

#if canImport(UIKit)
private extension Typography.Weight {
    /// UIKit names a symbol's weights apart from a font's.
    var symbolWeight: UIImage.SymbolWeight {
        switch self {
        case .light: .light
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}
#endif

/// The general pasteboard, written the same way on both platforms.
enum Pasteboard {
    static func copy(_ text: String) {
        #if canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    /// The picture in the file at `url`, whole, as the file has it. False if it cannot be read as one.
    @discardableResult static func copy(pictureAt url: URL) -> Bool {
        #if canImport(AppKit)
        guard let image = NSImage(contentsOf: url) else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.writeObjects([image])
        #else
        guard let image = UIImage(contentsOfFile: url.path) else { return false }
        UIPasteboard.general.image = image
        return true
        #endif
    }
}
