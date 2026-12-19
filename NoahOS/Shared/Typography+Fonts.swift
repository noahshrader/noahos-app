import SwiftUI

/// `Typography` as fonts, for the text view (AppKit or UIKit) and for SwiftUI.
extension Typography {
    func platformFont(_ role: Role) -> PlatformFont {
        switch role {
        case .code, .frontmatter: .monospacedSystemFont(ofSize: size(role), weight: .regular)
        default: .systemFont(ofSize: size(role), weight: weight(role).platformWeight)
        }
    }

    /// The room to add between the lines of `role` in SwiftUI so that they are as far apart as in the text view, which sets them taller
    /// than the font's own.
    func lineSpacing(_ role: Role) -> CGFloat {
        let font = platformFont(role)
        return max(lineHeight(role) - (font.ascender - font.descender + font.leading).rounded(), 0)
    }

    /// A checkbox's symbol: the editor draws it and the Tasks view shows it, so that the two are one picture.
    func checkboxImage(checked: Bool) -> PlatformImage? {
        PlatformImage.symbol(checked ? "checkmark.circle.fill" : "circle", pointSize: checkboxSide, weight: checkboxWeight,
                             colors: checked ? [.white, Palette.accent] : [Palette.secondaryLabel], description: checked ? "Checked" : "Unchecked")
    }

    func font(_ role: Role) -> Font {
        switch role {
        case .code, .frontmatter: .system(size: size(role), design: .monospaced)
        default: .system(size: size(role), weight: weight(role).swiftUIWeight)
        }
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
