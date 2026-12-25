import Foundation

/// The heading levels the formatting controls offer, and what they are called there. A note's title is its level 1, and 2 and 6 are left out, so there are three
/// to choose from, besides Body: a Heading, a Subheading and a Sub-subheading (levels 3, 4 and 5, the sizes the editor gives them). The same on the Mac and the
/// phone, in one place. A note can still hold the others (typed, or written elsewhere), and they are shown as they are.
nonisolated enum HeadingLevels {
    /// The levels offered, largest first.
    static let offered = Array(range)
    private static let range = 3...5
    /// The level a line that is only a bold label becomes (Clean Up Formatting): the Subheading.
    static let label = 4

    /// The offered level nearest to `level`: Clean Up Formatting puts every heading of a note on one of the three, the title's level and the one under it (1 and 2)
    /// on the Heading, and a sixth on the Sub-subheading.
    static func nearest(to level: Int) -> Int { min(max(level, range.lowerBound), range.upperBound) }

    /// What a level is called in a menu.
    static func name(of level: Int) -> String {
        switch level {
        case 3: "Heading"
        case 4: "Subheading"
        case 5: "Sub-subheading"
        default: "Heading \(level)"
        }
    }
}
