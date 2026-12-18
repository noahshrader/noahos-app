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
