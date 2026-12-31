import SwiftUI

/// The accent colour the text and drawing code reads (`Palette.accent`): the Noah Shrader theme's, the person's choice, or nil, where the system's own is used. The windows set it from the
/// workspace's settings (`AppearanceSetting`), before what they hold is drawn; what was styled with the old one is styled again by the type's change (`Typography.accent`).
enum AccentTheme {
    static var choice: AccentChoice?
    /// The theme's ink, which text is set in on the light page (`Theme.ink`, `Palette.label`); nil for the system's.
    static var ink: AccentChoice.RGB?

    /// The system's own accent: what the default theme wears.
    static var system: PlatformColor {
        #if canImport(AppKit)
        .controlAccentColor
        #else
        .systemBlue
        #endif
    }

    /// The accent where it is a solid that white is set on (a badge, a selected day, a checked box): the deep shade on either page, which white reads on, where the brand's own on a dark page would not.
    static var solid: PlatformColor {
        guard let choice else { return system }
        return PlatformColor(red: choice.deep.red, green: choice.deep.green, blue: choice.deep.blue, alpha: 1)
    }

    /// The colour of the `index`th of the colours drawn beside `accent` (`AccentChoice.companions`): for a chart's series. Where the theme has no accent, `fallback`, the system's own.
    static func companion(_ index: Int, to accent: AccentChoice?, fallback: Color) -> Color {
        guard let accent else { return fallback }
        let others = accent.companions()
        return Color(color(others[index % others.count]))
    }

    /// The colour of a status read as text: good is sage and a concern is clay (a status keeps its colour whichever accent is chosen); nil where the theme has no accent, and the system's green and orange are used.
    static func status(_ tone: GoalsStatus.Tone, accent: AccentChoice?) -> Color? {
        guard accent != nil else { return nil }
        switch tone {
        case .good: return Color(color(.sage))
        case .concern: return Color(color(.clay))
        case .neutral: return nil
        }
    }

    /// `choice`'s colour for a light or a dark page: the deep shade to read on the light page, the brand's own on the dark.
    static func color(_ choice: AccentChoice) -> PlatformColor {
        func make(_ rgb: AccentChoice.RGB) -> PlatformColor { PlatformColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1) }
        #if canImport(AppKit)
        return PlatformColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? make(choice.fill) : make(choice.deep)
        }
        #else
        return PlatformColor { traits in traits.userInterfaceStyle == .dark ? make(choice.fill) : make(choice.deep) }
        #endif
    }
}

extension Typography {
    /// The accent colour for what is drawn in SwiftUI: the theme's, or the system's.
    var accentTint: Color { accent.map { Color(AccentTheme.color($0)) } ?? .accentColor }
    /// The accent for a solid that white is set on (`AccentTheme.solid`).
    var accentSolid: Color { accent.map { Color(red: $0.deep.red, green: $0.deep.green, blue: $0.deep.blue) } ?? .accentColor }
}

extension EnvironmentValues {
    /// The accent colour in use (`Typography.accentTint`), which the window sets: where a view fills or tints with the accent it reads this, not `Color.accentColor`, which is the system's.
    @Entry var accentTint = Color.accentColor
    /// The accent for a solid that white is set on (`Typography.accentSolid`).
    @Entry var accentSolid = Color.accentColor
}

extension View {
    /// Dresses what is below in `typography`'s accent: the controls' tint, and what reads `accentTint`.
    func accented(by typography: Typography) -> some View {
        AccentTheme.choice = typography.accent
        AccentTheme.ink = typography.theme.ink
        return foregroundStyle(typography.theme.ink == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(Color(Palette.label)))      // the text every view that names no colour is in: the theme's ink, and what is derived from it (`.secondary`)
            .environment(\.accentTint, typography.accentTint).environment(\.accentSolid, typography.accentSolid).tint(typography.accent == nil ? nil : typography.accentTint)
    }
}
