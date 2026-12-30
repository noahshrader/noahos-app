#if os(iOS)
import SwiftUI
import UIKit

// The system's text styles in the theme's typefaces: what the iPhone's own screens (and the shared views it shows) set in place of `.font(.footnote)` and its kind, so that a themed workspace
// is in its typefaces on every screen. A style keeps the size the system gives it, so the screens keep their proportions and follow the text size setting; only the face changes.

extension Typography {
    /// A system text style as the phone's own screens set it, in the theme's typeface for `voice`: the size the system gives that style (as the text size setting makes it), so the
    /// screens keep their proportions and only the face changes. In the default theme it is the system's own, exactly. `weight` is the style's own (headline is semibold) unless given.
    func phoneUIFont(_ style: UIFont.TextStyle, voice: Voice = .body, weight: Weight? = nil) -> UIFont {
        let system = UIFont.preferredFont(forTextStyle: style)
        guard let face = theme.face(for: voice) else {
            return weight.map { UIFont.systemFont(ofSize: system.pointSize, weight: $0.platformWeight) } ?? system
        }
        return face.font(size: system.pointSize, weight: weight ?? (style == .headline ? .semibold : .regular))
    }

    /// The look of a large title, as the navigation bar draws one (`PhoneChrome`): the heading typeface in the system's large title size.
    var screenTitleFont: UIFont { phoneUIFont(.largeTitle, voice: .heading, weight: .bold) }

    /// `phoneUIFont` for SwiftUI.
    func phoneFont(_ style: Font.TextStyle, voice: Voice = .body, weight: Weight? = nil) -> Font {
        guard theme.face(for: voice) != nil else { return weight.map { .system(style).weight($0.swiftUIWeight) } ?? .system(style) }
        return Font(phoneUIFont(style.uiStyle, voice: voice, weight: weight) as CTFont)
    }

    /// The headings of a list or page section ("Folders", a day, "Today"): UIKit's own prominent grouped-header size and weight, in the heading typeface.
    var sidebarHeadingFont: Font { Font(sidebarHeadingUIFont as CTFont) }

    /// `sidebarHeadingFont` for UIKit's lists.
    var sidebarHeadingUIFont: UIFont {
        let system = UIListContentConfiguration.prominentInsetGroupedHeader().textProperties.font
        return theme.face(for: .heading)?.font(size: system.pointSize, weight: .semibold) ?? system
    }

    /// The text of every screen that sets none of its own (a list's rows, a form's fields) in the theme's text typeface at the body's size; nil where the theme leaves it to the system.
    var screenFont: Font? { theme.face(for: .body) == nil ? nil : phoneFont(.body) }
}

private extension Font.TextStyle {
    var uiStyle: UIFont.TextStyle {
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
    /// Text in a system text style, in the theme's typeface (`Typography.phoneFont`): what `.font(.footnote)` is, for a screen of a themed workspace.
    func phoneFont(_ style: Font.TextStyle, voice: Typography.Voice = .body, weight: Typography.Weight? = nil) -> some View {
        modifier(PhoneFont { $0.phoneFont(style, voice: voice, weight: weight) })
    }

    /// The headings of the folder sidebar ("Folders", "Tags"): UIKit's own prominent grouped-header size and weight, so that every heading of this kind on the phone (the Tasks view's
    /// days among them) is the same, in the theme's heading typeface.
    func sidebarHeadingFont() -> some View { modifier(PhoneFont { $0.sidebarHeadingFont }) }
}

private struct PhoneFont: ViewModifier {
    @Environment(\.typography) private var typography
    let font: (Typography) -> Font

    func body(content: Content) -> some View { content.font(font(typography)) }
}
#endif
