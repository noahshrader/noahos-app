import SwiftUI

/// What a note's menu offers on the phone, one definition for the menu on the open note (the ellipsis at the top right, which acts on the
/// text as it is typed) and for the menu on a note in a list (held down, which acts on the note's file): moving it to another folder, cleaning up
/// its formatting, and enabling or disabling its properties. What the Mac's menu on a note has besides, the phone has elsewhere (pin is a swipe, and delete is a swipe and an item of the menu of a note held down, which asks first).
struct NoteMenuItems: View {
    /// Whether the note can be changed: not one whose text is still in iCloud.
    var canEdit = true
    /// What can be done with the note's properties now; nil if they are shown as written.
    let propertiesChange: PropertiesChange?
    /// Where the note can be moved to (`[FolderNode].destinations(forMovingNoteIn:inbox:)`), and what moves it into the folder it is given.
    let destinations: (topLevel: Bool, folders: [MoveDestination])
    let move: (_ folder: String) -> Void
    let cleanUp: () -> Void
    let changeProperties: (PropertiesChange) -> Void

    var body: some View {
        MoveMenu(destinations: destinations, move: move)
        Button("Clean Up Formatting", systemImage: "paintbrush", action: cleanUp).disabled(!canEdit)
        if let change = propertiesChange {
            Button(change.title, systemImage: change == .add ? "list.bullet.rectangle" : "rectangle.badge.minus") { changeProperties(change) }
                .disabled(!canEdit)
        }
    }
}
