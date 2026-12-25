import Foundation

/// The heading levels the formatting controls offer, and what they are called there. A note's title is its level 1, and 2 and 6 are left out, so there are three
/// to choose from, besides Body: a Heading, a Subheading and a Sub-subheading (levels 3, 4 and 5, the sizes the editor gives them). The same on the Mac and the
/// phone, in one place. A note can still hold the others (typed, or written elsewhere), and they are shown as they are.
nonisolated enum HeadingLevels {
    /// The levels offered, largest first.
    static let offered = [3, 4, 5]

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
