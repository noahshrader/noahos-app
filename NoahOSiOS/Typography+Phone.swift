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

extension EdgeInsets {
    /// The room around a sidebar heading: UIKit's own above and below it, none at the sides, so the heading is flush with the title above
    /// and the card below it, and sits the same distance from that card as "Folders" does.
    static var sidebarHeading: EdgeInsets { sidebarHeading(inset: 0) }

    /// The same, `inset` in from the sides: where a list's own margin is, to be flush with a card that is `inset` in from the edge.
    static func sidebarHeading(inset: CGFloat) -> EdgeInsets {
        let margins = UIListContentConfiguration.prominentInsetGroupedHeader().directionalLayoutMargins
        return EdgeInsets(top: margins.top, leading: inset, bottom: margins.bottom, trailing: inset)
    }
}
