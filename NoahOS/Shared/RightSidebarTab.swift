import Foundation

/// What the Mac's right sidebar shows, one at a time, chosen by the icons at the left of its header, and what the phone shows in its
/// tab bar beside Home and the notes.
enum RightSidebarTab: String, CaseIterable {
    case tasks, feed

    var title: String { switch self { case .tasks: "Tasks"; case .feed: "Feed" } }
    var symbol: String { switch self { case .tasks: "checkmark.circle"; case .feed: "dot.radiowaves.up.forward" } }
}

