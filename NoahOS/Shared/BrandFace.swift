import SwiftUI
import CoreText

/// The typefaces of the Noah Shrader theme, the files in `Fonts`: bundled, so a device needs nothing installed, and registered with the process the first time one is used.
/// Both are variable fonts, so a weight or a lightness is a setting of the face, not another file.
enum BrandFace {
    /// Headings: a serif of one weight, upright and italic, whose `EXPO` axis (-40 to 60) is how light the letters are: the lower, the heavier (and the wider). The site sets 10 and 20 (crisp; the italic is drawn heavier, so it is given
    /// more); the app's headings are a step bolder than the site's (`headingBoldness`).
    case exposure
    /// Text: a sans of weights 400 to 600 (the file goes to 700; the theme stops at semibold, `Typography.Weight.variableValue`), upright only (its italic is the upright slanted, as a browser does for a face with none).
    case instrumentSans

    private static let files = ["Exposure", "Exposure-Italic", "InstrumentSans"]

    /// Registers the files with the process, once, the first time a face is made. Whether it worked is told by the font made (`font`), not here: a file that is registered
    /// already (the system has it installed) is not an error.
    private static let registration: Void = {
        for file in files {
            if let url = Bundle.main.url(forResource: file, withExtension: "ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }()

    /// How much heavier than the site's own settings the app's headings are, in steps down the `EXPO` axis: a medium weight.
    private static let headingBoldness: CGFloat = 20

    /// Slant of the synthesized italic, as a share of the height: the system's own for a face with no italic.
    private static let slant: CGFloat = 0.2126

    /// The family a font in this face has (`PlatformFont.familyName`), which is how the face is told from the system's.
    private var family: String {
        switch self {
        case .exposure: "Exposure"
        case .instrumentSans: "Instrument Sans"
        }
    }

    /// The face a font is in, nil for a font of the system's or another's.
    static func of(_ font: PlatformFont) -> BrandFace? { [.exposure, .instrumentSans].first { $0.family == font.familyName } }

    /// How much lighter than the headings the serif is set in a block quote: back to the site's own settings, a step down from the app's bolder headings.
    static let quoteLightness: CGFloat = headingBoldness

    /// The face at `size`, in `weight` (the sans's; the serif has one) and italic; the system's font where the face cannot be made. `lightness` is how many steps up the serif's `EXPO` axis it is
    /// set from the headings' (the sans has none).
    func font(size: CGFloat, weight: Typography.Weight = .regular, italic: Bool = false, lightness: CGFloat = 0) -> PlatformFont {
        _ = Self.registration
        let name: String, axis: String, value: CGFloat
        switch self {
        case .exposure: (name, axis, value) = (italic ? "Exposure-Italic" : "Exposure-Regular", "EXPO", (italic ? 20 : 10) - Self.headingBoldness + lightness)
        case .instrumentSans: (name, axis, value) = ("InstrumentSans-Regular", "wght", weight.variableValue)
        }
        // The axis is named by its four-letter tag, as a number.
        let tag = axis.utf8.reduce(0) { $0 << 8 | UInt32($1) }
        let variation = PlatformFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        var descriptor = PlatformFontDescriptor(fontAttributes: [.name: name, variation: [NSNumber(value: tag): value]])
        if italic, self == .instrumentSans { descriptor = descriptor.slanted(Self.slant) }
        if let font = descriptor.font(size: size), font.familyName == family { return font }
        return .systemFont(ofSize: size, weight: weight.platformWeight)
    }

    /// `font` (in this face) made bold and/or italic.
    func restyled(_ font: PlatformFont, bold: Bool, italic: Bool) -> PlatformFont {
        self.font(size: font.pointSize, weight: bold ? .bold : .regular, italic: italic)
    }
}

extension Theme {
    /// The face the theme sets a voice in; nil where it leaves the voice to the system's (code, always, and everything in the default theme).
    func face(for voice: Typography.Voice) -> BrandFace? {
        switch (self, voice) {
        case (.noahShrader, .heading): .exposure
        case (.noahShrader, .body): .instrumentSans
        default: nil
        }
    }
}

private extension Typography.Weight {
    /// Where the weight is on the sans's `wght` axis. The theme has no bold: its heaviest sans is semibold, which is what a bold run, a bold role and a semibold one all are.
    var variableValue: CGFloat {
        switch self {
        case .light, .regular: 400
        case .semibold, .bold: 600
        }
    }
}

#if canImport(AppKit)
private typealias PlatformFontDescriptor = NSFontDescriptor
private extension NSFontDescriptor {
    func font(size: CGFloat) -> NSFont? { NSFont(descriptor: self, size: size) }
    func slanted(_ slant: CGFloat) -> NSFontDescriptor { withMatrix(AffineTransform(m11: 1, m12: 0, m21: slant, m22: 1, tX: 0, tY: 0)) }
}
#else
private typealias PlatformFontDescriptor = UIFontDescriptor
private extension UIFontDescriptor {
    func font(size: CGFloat) -> UIFont? { UIFont(descriptor: self, size: size) }
    func slanted(_ slant: CGFloat) -> UIFontDescriptor { withMatrix(CGAffineTransform(a: 1, b: 0, c: slant, d: 1, tx: 0, ty: 0)) }
}
#endif
