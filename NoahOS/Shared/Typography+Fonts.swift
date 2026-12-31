import SwiftUI

/// `Typography` as fonts, for the text view (AppKit or UIKit) and for SwiftUI.
extension Typography {
    func platformFont(_ role: Role, weight: Weight? = nil) -> PlatformFont {
        let voice = voice(role), weight = weight ?? self.weight(role)
        if voice == .code { return .monospacedSystemFont(ofSize: size(role), weight: .regular) }
        if let face = theme.face(for: voice) { return face.font(size: size(role), weight: weight) }
        return .systemFont(ofSize: size(role), weight: weight.platformWeight)
    }

    /// The font of a block quote over `body`, the text's font: the same where the theme leaves quotes in the text's face, and in the Noah Shrader theme the heading serif's italic, a weight lighter than the headings, at the size
    /// the headings are scaled to (`Theme.headingScale`), as the serif sits small on its line.
    func quoteFont(over body: PlatformFont) -> PlatformFont {
        guard theme.setsQuotesInSerif else { return body }
        return BrandFace.exposure.font(size: (body.pointSize * theme.headingScale * 2).rounded() / 2, italic: true, lightness: BrandFace.quoteLightness)
    }

    /// The height a line of `font` in `role` is set to in a text view: the role's line height, or the font's own where that is taller (a heading's emoji).
    func fixedLineHeight(_ role: Role, font: PlatformFont) -> CGFloat {
        max(lineHeight(role), (font.ascender - font.descender + font.leading).rounded(.up))
    }

    /// How far text in a line set to `fixedLineHeight` is raised to be centred in it: a line taller than the font's own is given the difference above the text, which leaves it low beside
    /// what is centred in the line (a checkbox).
    func lineCentering(_ role: Role, font: PlatformFont) -> CGFloat {
        (fixedLineHeight(role, font: font) - (font.ascender - font.descender + font.leading)) / 2
    }

    /// A checkbox's symbol: the editor draws it and the Tasks view shows it, so that the two are one picture.
    func checkboxImage(checked: Bool) -> PlatformImage? {
        PlatformImage.symbol(checked ? "checkmark.circle.fill" : "circle", pointSize: checkboxSide, weight: checkboxWeight,
                             colors: checked ? [.white, AccentTheme.solid] : [Palette.secondaryLabel], description: checked ? "Checked" : "Unchecked")
    }

    func font(_ role: Role, weight: Weight? = nil) -> Font {
        let voice = voice(role)
        if voice == .code { return .system(size: size(role), design: .monospaced) }
        if theme.face(for: voice) != nil { return Font(platformFont(role, weight: weight) as CTFont) }
        return .system(size: size(role), weight: (weight ?? self.weight(role)).swiftUIWeight)
    }
}

extension Typography.Weight {
    var platformWeight: PlatformFont.Weight {
        switch self {
        case .light: .light
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
    }

    var swiftUIWeight: Font.Weight {
        switch self {
        case .light: .light
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
    }
}

extension EnvironmentValues {
    /// The type scale in use; the window sets it from the person's chosen base size.
    @Entry var typography = Typography()
}
