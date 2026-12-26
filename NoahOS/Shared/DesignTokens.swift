import SwiftUI

/// Corner radii, named for what is rounded, so that the same kind of thing is the same everywhere. All are drawn with the continuous corner (`RoundedRectangle(radius:)`).
enum Radius {
    /// A panel or a card: the note panel, a card of the Progress page, a group of rows on the phone.
    static let panel: CGFloat = 20
    /// A floating panel over the window: search.
    static let overlay: CGFloat = 22
    /// A row's highlight or drop target.
    static let row: CGFloat = 10
    /// A box inside a page: a note in the sidebar's feed, a group in the conflict sheet.
    static let box: CGFloat = 8
    /// A picture, a thumbnail, a table or an embed, a control's highlight.
    static let small: CGFloat = 6
    /// A bar or a block in a chart.
    static let bar: CGFloat = 4
    /// A small swatch.
    static let swatch: CGFloat = 2
}

/// The size of an icon's glyph, in points.
enum Glyph {
    /// In the window's toolbars and headers (`HeaderIcon`); the copy button of a code block is drawn at it too.
    static let toolbar: CGFloat = 14
}

extension RoundedRectangle {
    init(radius: CGFloat) { self.init(cornerRadius: radius, style: .continuous) }
}

extension Palette {
    /// How much of the label colour a fill is: a faint box behind code or an embed, a soft one behind a bar or a card, a line or a highlight, and a tint that needs to be seen.
    /// The editor's boxes (drawn in a `PlatformColor`) and the chrome around them (SwiftUI) use the same four.
    enum Fill {
        static let faint: CGFloat = 0.05
        static let soft: CGFloat = 0.08
        static let strong: CGFloat = 0.1
        static let tint: CGFloat = 0.12
    }
}
