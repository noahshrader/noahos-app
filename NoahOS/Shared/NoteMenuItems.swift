import SwiftUI

/// What a note's menu offers, one definition for both apps and for each place the menu is: moving the note to another folder, cleaning up its
/// formatting, enabling or disabling its properties, and exporting it as a PDF. On the phone it is the menu on the open note (the ellipsis at the top right, which acts on
/// the text as it is typed) and on a note in a list (held down, which acts on the note's file); on the Mac, the menu on a note in the list. What a
/// menu has besides is its own: the Mac's opens a window, pins, renames and deletes; the phone's pin is a swipe, and delete is a swipe and an item of
/// the menu of a note held down, which asks first.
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
    /// Writes the note as a PDF (`NotePDF`): the Mac asks where to keep it, the phone shares it.
    let exportPDF: () -> Void

    var body: some View {
        MoveMenu(destinations: destinations, move: move)
        Button("Clean Up Formatting", systemImage: "paintbrush", action: cleanUp).disabled(!canEdit)
        if let change = propertiesChange {
            Button(change.title, systemImage: change == .add ? "list.bullet.rectangle" : "rectangle.badge.minus") { changeProperties(change) }
                .disabled(!canEdit)
        }
        Button(NotePDF.menuTitle, systemImage: "arrow.down.doc", action: exportPDF)
    }
}

/// Pins the note, or takes its pin away: the one wording and symbol, in a menu and in a swipe.
struct PinButton: View {
    let isPinned: Bool
    let action: () -> Void

    var body: some View { Button(isPinned ? .unpin : .pin, perform: action) }
}

/// The destructive Delete of a menu or a swipe (a note, a folder, a task). What is deleted is asked about first where it matters (`confirmingDeletion`).
struct DeleteButton: View {
    let action: () -> Void

    var body: some View { Button(.delete, perform: action).destructiveTint() }
}

extension View {
    /// A destructive button is red in every theme. The theme's accent is set as the window's tint (`accented(by:)`), and a swipe's button (and a prominent or bordered one) is drawn in the tint,
    /// not in the red its role has: so the buttons that delete or discard say so here. The other system-coloured buttons (a pin's orange, details' blue) keep their colour the same way.
    func destructiveTint() -> some View { tint(.red) }
}
