import SwiftUI
import UIKit

extension Typography {
    /// The type scale on the phone: the system's body size, as the person's text size setting makes it (as at the time it is read), in the workspace's theme.
    static func phone(theme: Theme = .standard, accent: AccentChoice = .standard) -> Typography { Typography(base: UIFontMetrics.default.scaledValue(for: 17), theme: theme, accent: accent) }
}

/// How the phone's screens are dressed: the type scale, set again when the person changes the text size (which the scale is worked out from) or the theme, whether links are chips,
/// and the system's own bars (`PhoneChrome`).
private struct PhoneAppearanceSetting: ViewModifier {
    let workspace: PhoneWorkspace
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        _ = textSize      // read, so that the scale follows it
        let typography = Typography.phone(theme: workspace.state.theme, accent: workspace.state.accent)
        return content
            .environment(\.typography, typography)
            .environment(\.showsLinkChips, workspace.state.linkChips)
            .accented(by: typography)
            .font(typography.screenFont)
            .task(id: typography) { PhoneChrome.apply(typography) }
    }
}

extension View {
    func usesPhoneAppearance(of workspace: PhoneWorkspace) -> some View { modifier(PhoneAppearanceSetting(workspace: workspace)) }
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
