import SwiftUI
import UIKit

extension Typography {
    /// The type scale on the phone: the system's body size, as the person's text size setting makes it (as at the time it is read).
    static var phone: Typography { Typography(base: UIFontMetrics.default.scaledValue(for: 17)) }
}

extension Font {
    /// The headings of the folder sidebar ("Folders", "Tags"): UIKit's own prominent grouped-header font, so that every heading of this
    /// kind on the phone (the Tasks view's days among them) is the same size and weight.
    static var sidebarHeading: Font { Font(UIListContentConfiguration.prominentInsetGroupedHeader().textProperties.font) }
}

/// What the phone's screens share between them.
enum PhoneLayout {
    /// The space above the heading of a section, from the end of the section before it: what a plain list (Tasks, the notes list) leaves, which a
    /// page of cards (Progress, the Feed) is made to leave too, measured from a card's edge as a list's is from its last row's edge.
    static let sectionGap = SectionCard.gap
}

extension EdgeInsets {
    /// The room around the heading of a section on a page with no list (Progress, the Feed), none at the sides, so the heading is flush with the
    /// title above and the card below it. Above it `PhoneLayout.sectionGap`, which is the space a plain list (Tasks, the notes list) leaves between
    /// its sections; below it UIKit's own for a sidebar's heading, the room a list's heading has above its first row.
    static var sectionHeading: EdgeInsets {
        let margins = UIListContentConfiguration.prominentInsetGroupedHeader().directionalLayoutMargins
        return EdgeInsets(top: PhoneLayout.sectionGap, leading: 0, bottom: margins.bottom, trailing: 0)
    }

    /// A section's heading when it is a row of a list, not a section's header (Tasks, where the days are rows so that a reminder can be dragged from one to
    /// another): the room a plain list gives a section's header (UIKit's header margins above and below, `PhoneLayout.sectionGap` after the section
    /// before it), with the list's own margin at the sides, so the first heading sits where every other list's does. The list's
    /// `defaultMinListRowHeight` is 0 there, or a heading row would be as tall as a reminder's.
    static func headingRow(isFirst: Bool) -> EdgeInsets {
        let margins = UIListContentConfiguration.header().directionalLayoutMargins
        return EdgeInsets(top: isFirst ? margins.top : PhoneLayout.sectionGap, leading: 16, bottom: margins.bottom, trailing: 16)
    }
}
