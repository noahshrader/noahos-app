import SwiftUI

// The system's text styles in the theme's typefaces, for both apps: what a screen sets in place of `.font(.footnote)` and its kind, so that a themed workspace is in its typefaces everywhere.
// A style keeps the size the system gives it (as the text size setting makes it, on the phone), so screens keep their proportions and follow the setting; only the face changes. In the default
// theme every one of them is the system's own, exactly.
//
// Two layers, so that nothing depends on a screen remembering: `screenFont` is the default of every screen (set once, where each app dresses its windows: `AppearanceSetting`,
// `PhoneAppearanceSetting`), so text that names no font is in the theme's text typeface; and `themedFont` is what a view that does name a style sets instead of the system's.

extension Typography {
    /// A system text style in the theme's typeface for `voice`: the size the system gives that style, so that only the face changes. In the default theme it is the system's own, exactly.
    /// `weight` is the style's own (a headline is semibold) unless given.
    func themedPlatformFont(_ style: PlatformFont.TextStyle, voice: Voice = .body, weight: Weight? = nil) -> PlatformFont {
        let system = PlatformFont.preferredFont(forTextStyle: style)
        if voice == .code { return .monospacedSystemFont(ofSize: system.pointSize, weight: (weight ?? .regular).platformWeight) }
        guard let face = theme.face(for: voice) else {
            return weight.map { PlatformFont.systemFont(ofSize: system.pointSize, weight: $0.platformWeight) } ?? system
        }
        return face.font(size: system.pointSize, weight: weight ?? (style == .headline ? .semibold : .regular))
    }

    /// `themedPlatformFont` for SwiftUI.
    func themedFont(_ style: Font.TextStyle, voice: Voice = .body, weight: Weight? = nil) -> Font {
        if voice == .code { return .system(style, design: .monospaced).weight((weight ?? .regular).swiftUIWeight) }
        guard theme.face(for: voice) != nil else { return weight.map { .system(style).weight($0.swiftUIWeight) } ?? .system(style) }
        return Font(themedPlatformFont(style.platformStyle, voice: voice, weight: weight) as CTFont)
    }

    /// Text of a size of its own (a field that is bigger than a body line, a chip's label), in the theme's text typeface; the system's at that size in the default theme.
    func font(size: CGFloat, weight: Weight = .regular) -> Font {
        guard let face = theme.face(for: .body) else { return .system(size: size, weight: weight.swiftUIWeight) }
        return Font(face.font(size: size, weight: weight) as CTFont)
    }

    /// The text of every screen that sets none of its own (a list's rows, a form's fields) in the theme's text typeface at the body's size; nil where the theme leaves it to the system.
    var screenFont: Font? { theme.face(for: .body) == nil ? nil : themedFont(.body) }
}

private extension Font.TextStyle {
    var platformStyle: PlatformFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

extension View {
    /// Text in a system text style, in the theme's typeface (`Typography.themedFont`): what `.font(.footnote)` is, for a screen of a themed workspace.
    func themedFont(_ style: Font.TextStyle, voice: Typography.Voice = .body, weight: Typography.Weight? = nil) -> some View {
        modifier(ThemedFont { $0.themedFont(style, voice: voice, weight: weight) })
    }

    /// Text of a size of its own, in the theme's text typeface (`Typography.font(size:weight:)`).
    func themedFont(size: CGFloat, weight: Typography.Weight = .regular) -> some View {
        modifier(ThemedFont { $0.font(size: size, weight: weight) })
    }
}

/// Sets a font worked out from the type scale in use: its own modifier, so the view that asks for it need not read the environment.
struct ThemedFont: ViewModifier {
    @Environment(\.typography) private var typography
    let font: (Typography) -> Font

    func body(content: Content) -> some View { content.font(font(typography)) }
}

#if os(iOS)
import UIKit

// What only the phone has: UIKit's own prominent headings and the navigation bar's large title, in the theme's typefaces.
extension Typography {
    /// The look of a large title, as the navigation bar draws one (`PhoneChrome`): the heading typeface in the system's large title size.
    var screenTitleFont: UIFont { themedPlatformFont(.largeTitle, voice: .heading, weight: .bold) }

    /// The headings of a list or page section ("Folders", a day, "Today"): UIKit's own prominent grouped-header size and weight, in the heading typeface.
    var sidebarHeadingFont: Font { Font(sidebarHeadingUIFont as CTFont) }

    /// `sidebarHeadingFont` for UIKit's lists.
    var sidebarHeadingUIFont: UIFont {
        let system = UIListContentConfiguration.prominentInsetGroupedHeader().textProperties.font
        return theme.face(for: .heading)?.font(size: system.pointSize, weight: .semibold) ?? system
    }
}

extension View {
    /// The headings of the folder sidebar ("Folders", "Tags"): UIKit's own prominent grouped-header size and weight, so that every heading of this kind on the phone (the Tasks view's
    /// days among them) is the same, in the theme's heading typeface.
    func sidebarHeadingFont() -> some View { modifier(ThemedFont { $0.sidebarHeadingFont }) }
}
#endif
