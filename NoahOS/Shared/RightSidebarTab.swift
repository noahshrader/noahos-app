import Foundation

/// What the phone shows in its tab bar beside the notes, and the names the Mac's pages use for them: the right sidebar shows Tasks, and the Feed is a page of its own, chosen in the sidebar.
enum RightSidebarTab: String, CaseIterable {
    case tasks, feed

    var title: String { switch self { case .tasks: "Tasks"; case .feed: "Feed" } }
    var symbol: String { switch self { case .tasks: "checklist"; case .feed: "dot.radiowaves.up.forward" } }
}

