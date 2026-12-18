import UIKit

extension Typography {
    /// The type scale on the phone: the system's body size, as the person's text size setting makes it (as at the time it is read).
    static var phone: Typography { Typography(base: UIFontMetrics.default.scaledValue(for: 17)) }
}
