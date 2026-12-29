import SwiftUI
import UIKit

extension Typography {
    /// The type scale on the phone: the system's body size, as the person's text size setting makes it (as at the time it is read), in the vault's theme.
    static func phone(theme: Theme = .standard) -> Typography { Typography(base: UIFontMetrics.default.scaledValue(for: 17), theme: theme) }
}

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

/// How the phone's screens are dressed: the type scale, set again when the person changes the text size (which the scale is worked out from) or the theme, whether links are chips,
/// and the system's own bars (`PhoneChrome`).
private struct PhoneAppearanceSetting: ViewModifier {
    let vault: PhoneVault
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        _ = textSize      // read, so that the scale follows it
        let typography = Typography.phone(theme: vault.state.theme)
        return content
            .environment(\.typography, typography)
            .environment(\.showsLinkChips, vault.state.linkChips)
            .font(typography.screenFont)
            .task(id: typography) { PhoneChrome.apply(typography) }
    }
}

extension View {
    func usesPhoneAppearance(of vault: PhoneVault) -> some View { modifier(PhoneAppearanceSetting(vault: vault)) }
}

extension View {
    /// Text in a system text style, in the theme's typeface (`Typography.phoneFont`): what `.font(.footnote)` is, for a screen of a themed vault.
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

/// What the phone's screens share between them.
enum PhoneLayout {
    /// The space above the heading of a section, from the end of the section before it: what a plain list (Tasks, the notes list) leaves, which a
    /// page of cards (the Feed) is made to leave too, measured from a card's edge as a list's is from its last row's edge.
    static let sectionGap = SectionCard.gap
}

extension EdgeInsets {
    /// The room around the heading of a section on a page with no list (the Feed), none at the sides, so the heading is flush with the
    /// title above and the card below it. Above it `PhoneLayout.sectionGap`, which is the space a plain list (Tasks, the notes list) leaves between
    /// its sections; below it UIKit's own for a sidebar's heading, the room a list's heading has above its first row.
    static var sectionHeading: EdgeInsets {
        let margins = UIListContentConfiguration.prominentInsetGroupedHeader().directionalLayoutMargins
        return EdgeInsets(top: PhoneLayout.sectionGap, leading: 0, bottom: margins.bottom, trailing: 0)
    }

    /// The sides of a row of a list whose room above and below is drawn by the row itself (`HeadingRowRoom`): the list's own margin, and nothing
    /// above or below, which would be room a tap does not reach.
    static let listRowSides = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
}

/// The room a plain list gives a section's header (UIKit's header margins above and below it, and `PhoneLayout.sectionGap` from the end of the
/// section before to the heading: a list of sections is set to it with `afterSection` as its `listSectionSpacing`, the notes lists), where the headings are rows of the list, not sections' headers (Tasks, where the days are rows so that a
/// reminder can be dragged from one to another). The rows draw it themselves, not as insets, so that a tap anywhere in it lands on them: the
/// heading row has `above` and `below` in it, and a row of `afterSection` ends each section. The list's `defaultMinListRowHeight` is 0 there, or
/// those rows would be as tall as a reminder's.
enum HeadingRowRoom {
    private static var margins: NSDirectionalEdgeInsets { UIListContentConfiguration.header().directionalLayoutMargins }
    static var above: CGFloat { margins.top }
    static var below: CGFloat { margins.bottom }
    /// The rest of `PhoneLayout.sectionGap`, under a section's last row, before the next heading's `above`.
    static var afterSection: CGFloat { max(PhoneLayout.sectionGap - margins.top, 0) }
}
