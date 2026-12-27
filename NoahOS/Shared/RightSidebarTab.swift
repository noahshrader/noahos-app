import Foundation

/// What the Mac's right sidebar shows, one at a time, chosen by the icons at the left of its header, and what the phone shows in its
/// tab bar beside the notes.
enum RightSidebarTab: String, CaseIterable {
    case tasks, feed, scratchpad

    var title: String { switch self { case .tasks: "Tasks"; case .feed: "Feed"; case .scratchpad: Scratchpad.name } }
    var symbol: String { switch self { case .tasks: "checklist"; case .feed: "dot.radiowaves.up.forward"; case .scratchpad: Scratchpad.symbol } }
}

