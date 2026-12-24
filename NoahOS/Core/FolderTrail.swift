import Foundation

/// The places a person went through to the one a list shows, by opening a folder from the folders listed in another: the list's back button goes back through
/// them, one at a time, to the place each was opened from. Any other way of changing the place (the sidebar, a link, a search) starts the trail again.
nonisolated struct FolderTrail: Equatable, Sendable {
    /// The places left behind, the one before the open place last.
    private(set) var back: [SidebarItem] = []
    /// The place the last step led to: while the open place is another, the trail is not the way to it.
    private var end: SidebarItem?

    /// The place the back button goes to.
    var previous: SidebarItem? { back.last }

    /// A folder is opened from `place`: the trail goes on, and `place` is one step back.
    mutating func open(from place: SidebarItem, to folder: SidebarItem) {
        back.append(place)
        end = folder
    }

    /// Back one step: the place it goes to, which is then the end of what is left. Nil with nothing to go back to.
    mutating func goBack() -> SidebarItem? {
        guard let place = back.popLast() else { return nil }
        end = place
        return place
    }

    /// The open place is `place`, however it came to be: the trail is kept if this is where it leads, and dropped if it is anywhere else.
    mutating func placeChanged(to place: SidebarItem?) {
        if place != end { self = FolderTrail() }
    }
}
