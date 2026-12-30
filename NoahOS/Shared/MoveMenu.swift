import SwiftUI

/// "Move To" in the menu of a folder or a note: the places it can go (`[FolderNode].destinations`), the top level and then the folders as they
/// are nested, each one that has folders in it a submenu with "Move Here" and the folders in it. Not shown when there is nowhere else for it to go.
/// `move` is given the folder it is to be moved into (`""` for the top level).
struct MoveMenu: View {
    let destinations: (topLevel: Bool, folders: [MoveDestination])
    let move: (_ parent: String) -> Void

    var body: some View {
        if destinations.topLevel || !destinations.folders.isEmpty {
            Menu {
                if destinations.topLevel { Button(.topLevel) { move("") } }
                MoveDestinations(places: destinations.folders, move: move)
            } label: { WorkspaceMenuActionLabel(action: .moveTo) }
        }
    }
}

private struct MoveDestinations: View {
    let places: [MoveDestination]
    let move: (_ parent: String) -> Void

    var body: some View {
        ForEach(places) { place in
            if place.children.isEmpty {
                Button(place.name) { move(place.path) }
            } else {
                Menu(place.name) {
                    if place.isAllowed {
                        Button(.moveHere) { move(place.path) }
                        Divider()
                    }
                    MoveDestinations(places: place.children, move: move)
                }
            }
        }
    }
}
