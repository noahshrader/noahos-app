import AppKit
import SwiftUI

/// `Typography` as fonts, for the text view (AppKit) and for SwiftUI.
extension Typography {
    func nsFont(_ role: Role) -> NSFont {
        switch role {
        case .code, .frontmatter: .monospacedSystemFont(ofSize: size(role), weight: .regular)
        default: .systemFont(ofSize: size(role), weight: weight(role).nsWeight)
        }
    }

    func font(_ role: Role) -> Font {
        switch role {
        case .code, .frontmatter: .system(size: size(role), design: .monospaced)
        default: .system(size: size(role), weight: weight(role).swiftUIWeight)
        }
    }
}

private extension Typography.Weight {
    var nsWeight: NSFont.Weight {
        switch self {
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
    }

    var swiftUIWeight: Font.Weight {
        switch self {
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
