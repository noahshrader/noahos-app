import SwiftUI

/// The Today tab (the calendar): the current day's note, opened as it is, with nothing to go back to: no folder, no list. A tab while dailies are
/// enabled; the note is made on the Mac (`DailiesModel`) and arrives with the vault, so until then it says so. It follows the clock: after midnight
/// it is the next day's.
struct TodayScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        NavigationStack {
            if vault.url == nil {
                NeedsVault()
            } else {
                TimelineView(.everyMinute) { context in
                    if let note = vault.todayNote(on: context.date) {
                        NoteEditorScreen(note: note).id(note.id)      // a note of its own for each day: its text, its undo, its session
                    } else {
                        ContentUnavailableView("No note for today yet", systemImage: "calendar",
                                               description: Text("Each day's note is made on the Mac, and comes here with the vault."))
                            .toolbar { SearchToolbarItem() }
                    }
                }
            }
        }
    }
}
