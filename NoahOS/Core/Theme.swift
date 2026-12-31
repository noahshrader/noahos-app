import Foundation

/// How the app is dressed: its structure is the same in every theme, and the theme sets the nuances (so far the typefaces; radii, shadows and colour come next).
/// Kept in the workspace's settings (`WorkspaceState.theme`), so a device that opens the workspace wears the one the person chose, and offered in the Mac's Settings and the phone's.
nonisolated enum Theme: String, CaseIterable, Identifiable, Codable, Sendable {
    /// The system's own look: San Francisco, as the app has always been.
    case standard
    /// The person's own brand: Exposure for headings and Instrument Sans for text, the typefaces of their site.
    case noahShrader = "noahshrader"

    var id: String { rawValue }

    /// How much bigger than the scale's own size the headings are set: Exposure sits small on its line, so the theme's headings are a little larger.
    var headingScale: CGFloat {
        switch self {
        case .standard: 1
        case .noahShrader: 1.1
        }
    }

    /// Whether a block quote is set in the heading serif, in italic, where it would be the text's face: the brand's quotes are its serif's italic.
    var setsQuotesInSerif: Bool { self == .noahShrader }

    /// Whether the panel the note list, the note and the right sidebar are on is the site's paper (`PaperBackground`) where it would be the system's plain page. Only in the light appearance: a
    /// texture laid over a dark surface does not show.
    var hasPaper: Bool { self == .noahShrader }

    /// Whether the person picks the theme's accent colour (`AccentChoice`) where the system's accent would be: the brand's colours are the Noah Shrader theme's; the default theme is the system's blue.
    var hasAccentChoice: Bool { self == .noahShrader }

    /// The colour of the theme's text on its light page: the site's ink (`--color-brand-ink`), which the primary text is set in where the system's is black; nil where the system's is kept. The
    /// secondary and tertiary text are the same colour more faintly, as the system's are of its own. Only the light page has it: the dark page's text is the system's white.
    var ink: AccentChoice.RGB? { self == .noahShrader ? AccentChoice.RGB(0x454541) : nil }

    var label: String {
        switch self {
        case .standard: "Default"
        case .noahShrader: "Noah Shrader"
        }
    }
}
