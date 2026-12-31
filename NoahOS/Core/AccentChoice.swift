import Foundation

/// The accent colours of the Noah Shrader theme: the brand's own, from the site's colour tokens. The person picks one (`WorkspaceState.accent`, in Settings, and on the phone's Settings
/// page), and the theme's accent (selected days, checkboxes, link chips, badges, controls' tint) is that. The default theme has no choice: it keeps the system's blue.
///
/// The brand's colours are pastels, made to fill: they are the swatches and what is filled with them. As text, as an icon or as a ring on the light page they are too pale to read, so
/// each has a deeper shade (`deep`) of the same hue that is 4.5:1 on the page (`AccentChoiceTests`); on a dark page the colour itself reads, so it is used as it is.
nonisolated enum AccentChoice: String, CaseIterable, Identifiable, Codable, Sendable {
    case sage, jade, slate, lilac, clay, rust

    var id: String { rawValue }

    /// What a new workspace wears: the nearest to the system's blue.
    static let standard = AccentChoice.slate

    var label: String {
        switch self {
        case .sage: "Sage"
        case .jade: "Jade"
        case .slate: "Slate"
        case .lilac: "Lilac"
        case .clay: "Clay"
        case .rust: "Rust"
        }
    }

    /// A colour as its red, green and blue, each 0 to 1.
    struct RGB: Equatable, Sendable {
        let red: Double, green: Double, blue: Double

        init(_ hex: UInt32) {
            red = Double((hex >> 16) & 0xFF) / 255
            green = Double((hex >> 8) & 0xFF) / 255
            blue = Double(hex & 0xFF) / 255
        }

        /// The WCAG relative luminance.
        var luminance: Double {
            func linear(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// The WCAG contrast ratio against `other`.
        func contrast(with other: RGB) -> Double {
            let (a, b) = (luminance, other.luminance)
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }

    /// The site's colour: the swatch, and what is filled with the accent.
    var fill: RGB {
        switch self {
        case .sage: RGB(0xA9BC91)
        case .jade: RGB(0x98B6AC)
        case .slate: RGB(0xA5B5C9)
        case .lilac: RGB(0xB7ABC9)
        case .clay: RGB(0xC59580)
        case .rust: RGB(0xBD4A3D)
        }
    }

    /// The colour as text, an icon or a ring on the light page: the same hue, deep enough to read.
    var deep: RGB {
        switch self {
        case .sage: RGB(0x657D46)
        case .jade: RGB(0x547D6F)
        case .slate: RGB(0x5978A0)
        case .lilac: RGB(0x826BA6)
        case .clay: RGB(0xAA6344)
        case .rust: RGB(0xBD4A3D)
        }
    }

    /// The colours a chart's series use beside the accent, in the order they are given out: the other accents, the accent chosen left out so that nothing in a chart is drawn as the
    /// controls are. Ordered so that those a chart needs first (a few) are far apart in hue; rust, near clay's, is last.
    func companions() -> [AccentChoice] {
        [AccentChoice.sage, .clay, .slate, .lilac, .jade, .rust].filter { $0 != self }
    }

    /// What the light page is: the site's paper.
    static let lightPage = RGB(0xFFFEFB)
}
