import Foundation

/// How the app is dressed: its structure is the same in every theme, and the theme sets the nuances (so far the typefaces; radii, shadows and colour come next).
/// Kept in the vault's settings (`VaultState.theme`), so a device that opens the vault wears the one the person chose, and offered in the Mac's Settings and the phone's.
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

    /// How much bigger than the scale's own size the planner's day numbers are set.
    var dayNumberScale: CGFloat {
        switch self {
        case .standard: 1
        case .noahShrader: 1.25
        }
    }

    var label: String {
        switch self {
        case .standard: "Default"
        case .noahShrader: "Noah Shrader"
        }
    }
}
