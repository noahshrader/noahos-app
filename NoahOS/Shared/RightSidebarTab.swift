import Foundation

/// What the Mac's right sidebar shows, one at a time, chosen by the icons at the left of its header, and what the phone shows in its
/// tab bar beside the notes.
enum RightSidebarTab: String, CaseIterable {
    case tasks, goals, feed

    var title: String { switch self { case .tasks: "Tasks"; case .goals: "Goals"; case .feed: "Feed" } }
    var symbol: String { switch self { case .tasks: "checkmark.circle"; case .goals: "target"; case .feed: "dot.radiowaves.up.forward" } }
}

