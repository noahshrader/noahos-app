import SwiftUI

/// Corner radii, named for what is rounded, so that the same kind of thing is the same everywhere. All are drawn with the continuous corner (`RoundedRectangle(radius:)`).
enum Radius {
    /// A panel or a card: the note panel, a card on Home, a group of rows on the phone.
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
}

/// The size of an icon's glyph, in points.
enum Glyph {
    /// In the window's toolbars and headers (`HeaderIcon`); the copy button of a code block is drawn at it too.
    static let toolbar: CGFloat = 14
}

extension RoundedRectangle {
    init(radius: CGFloat) { self.init(cornerRadius: radius, style: .continuous) }
}

// MARK: Lines and fills
//
// Two tiers. The primitives (`Palette.Strength`, `Palette.Tone`) are one short scale of how much of a colour is laid down: a light value and a dark one for each step, the dark about three
// quarters of the light, since a white line on a dark surface reads stronger than a black one on a light surface. The semantic tokens (`Palette.Line`, `Palette.Fill`) name what a line or a fill
// is for, and are the only ones a view uses: no view sets an opacity of its own for a line or a fill, so the same kind of thing is drawn the same everywhere, in both apps and every theme.

extension Palette {
    /// How much of a colour a line or a fill lays down, in the light appearance and in the dark.
    struct Strength: Sendable {
        let light: CGFloat
        let dark: CGFloat
        func value(dark isDark: Bool) -> CGFloat { isDark ? dark : light }
        /// The light appearance's value of one step and the dark's of another: a line that is a step darker on the light page and unchanged on the dark.
        init(light: Strength, dark: Strength) { self.init(light: light.light, dark: dark.dark) }
        init(light: CGFloat, dark: CGFloat) { self.light = light; self.dark = dark }
    }

    /// The scale every line and fill is a step of. Used only by the tokens below.
    enum Tone {
        static let faint = Strength(light: 0.05, dark: 0.04)
        static let soft = Strength(light: 0.08, dark: 0.06)
        static let medium = Strength(light: 0.12, dark: 0.09)
        static let strong = Strength(light: 0.16, dark: 0.12)
        static let heavy = Strength(light: 0.20, dark: 0.15)
        /// The accent laid over a surface: stronger in the dark, where the same share of a colour is washed out against the near-black page.
        static let accent = Strength(light: 0.12, dark: 0.18)
    }

    /// The lines of the app, by what they are for.
    enum Line {
        /// A rule between rows or parts of the window: the panel's edges and the right sidebar's, the rule under the sidebar's top rows, the formatting bar's separators, a menu's rows. The lines of
        /// the window are a step darker on the light page than the fills' scale gives (`Strength(light:dark:)`): a light line on a light page is too faint to be a line.
        static var divider: PlatformColor { ink(at: Strength(light: Tone.medium, dark: Tone.soft)) }
        /// The outline of a container: a card, a thumbnail, the search panel, the task actions' capsule. On the phone it is the system's separator, the colour of the rules between the rows of
        /// its lists (which are drawn in it, `listRowSeparatorTint`), so that a card's edge and a row's rule are one line: on the dark page, and the system's own separator is too light on the
        /// light one, it is the text's colour at `Tone.strong`, as on the Mac; on the Mac the text's colour at `Tone.medium` on the dark page and `Tone.strong` on the light.
        static var border: PlatformColor {
            #if os(iOS)
            dynamic { $0 ? .separator : ink(at: Tone.strong) }
            #else
            ink(at: Strength(light: Tone.strong, dark: Tone.medium))
            #endif
        }
        /// The outline of a control that is tapped or dragged, small and among others like it, which needs to read as one at a glance: the planner's days, a table's grips. On the phone the same
        /// as `border`; on the Mac a step stronger.
        static var control: PlatformColor {
            #if os(iOS)
            border
            #else
            ink(at: Strength(light: Tone.heavy, dark: Tone.strong))
            #endif
        }
        /// A line that is part of a note: a table's grid and outline, an embed's outline, a horizontal rule.
        static var content: PlatformColor { ink(at: Tone.medium) }
        /// The dotted rule across a heading's row (`HeadingRule`): its dots are far apart, so it is drawn in the tertiary text colour.
        static var rule: PlatformColor { tertiaryLabel }
        /// The outline of what is selected (a table, an embed) or what a drag is over: the accent.
        static var selected: PlatformColor { accent }
        /// How thick a divider or a border is.
        static let width: CGFloat = 1
        /// How thick a line in a note is (a table's grid, an embed's outline): finer, since there are many of them close together.
        static let contentWidth: CGFloat = 0.5
    }

    /// The fills of the app, by what they are for.
    enum Fill {
        /// Behind a block of the note that is set apart: a code block, an embed's card, the properties box, a table's header row.
        static var subtle: PlatformColor { ink(at: Tone.faint) }
        /// Behind a small thing that needs a little more: inline code, a picture that is loading, a chart's track, a notice.
        static var muted: PlatformColor { ink(at: Tone.soft) }
        /// A control that is pressed or highlighted: a header icon, a search result, the chosen tab of a page's tabs.
        static var highlight: PlatformColor { ink(at: Tone.medium) }
        /// The accent laid over a surface: today's day, the pinned card, a link's chip, the cell being edited.
        static var accentTint: PlatformColor { accent(at: Tone.accent) }
        /// What a drag is over (a folder in the sidebar): the accent, strongly, so that it is seen under the pointer.
        static var target: PlatformColor { accent(at: Strength(light: 0.25, dark: 0.25)) }
        /// The window behind a panel that floats over it (search): dimmed, not hidden.
        static var scrim: PlatformColor { PlatformColor.black.withAlphaComponent(0.12) }
    }

    /// The text's colour (the theme's ink on the light page, white on the dark) at `strength`.
    static func ink(at strength: Strength) -> PlatformColor {
        dynamic { isDark in
            let base: PlatformColor = isDark ? .white : AccentTheme.ink.map { PlatformColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1) } ?? .black
            return base.withAlphaComponent(strength.value(dark: isDark))
        }
    }

    /// The accent at `strength`.
    static func accent(at strength: Strength) -> PlatformColor {
        let accent: PlatformColor = Palette.accent
        #if canImport(AppKit)
        return PlatformColor(name: nil) { appearance in
            var resolved = accent
            appearance.performAsCurrentDrawingAppearance { resolved = accent.usingColorSpace(.sRGB) ?? accent }
            return resolved.withAlphaComponent(strength.value(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua))
        }
        #else
        return PlatformColor { traits in accent.resolvedColor(with: traits).withAlphaComponent(strength.value(dark: traits.userInterfaceStyle == .dark)) }
        #endif
    }

    /// A colour that is made again for the light and the dark appearance.
    private static func dynamic(_ make: @escaping (_ isDark: Bool) -> PlatformColor) -> PlatformColor {
        #if canImport(AppKit)
        PlatformColor(name: nil) { make($0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua) }
        #else
        PlatformColor { make($0.userInterfaceStyle == .dark) }
        #endif
    }
}
