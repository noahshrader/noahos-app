import SwiftUI

/// The year's folder: its notes, and the note open from them, in a place of their own from the Notes tab (`PhoneVault.yearNoteSelection`), as
/// the inbox is. The folder is left out of the Notes tab's folders. A tab only while dailies are kept and the folder has a note.
struct YearScreen: View {
    @Environment(PhoneVault.self) private var vault
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        @Bindable var vault = vault
        if vault.url == nil {
            NavigationStack { NeedsVault() }
        } else if let place = vault.yearPlace {
            NavigationSplitView(preferredCompactColumn: $column) {
                NoteListScreen(place: place, groups: vault.yearGroups, selection: $vault.yearNoteSelection)
            } detail: {
                NoteDetail(id: vault.yearNoteSelection)
            }
            .onAppear { if vault.yearNoteSelection != nil { column = .detail } }      // a note chosen before the tab was first shown (a search)
            .onChange(of: vault.yearNoteSelection) { _, id in if id != nil { column = .detail } }      // a note opened from elsewhere (a search)
        } else {
            NavigationStack {
                ContentUnavailableView("No folder for this year yet", systemImage: "calendar")
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
