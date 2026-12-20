import SwiftUI

/// The inbox: the notes of the folder chosen in Settings on the Mac, and the note open from them, in a place of their own from the Notes tab
/// (`PhoneVault.inboxNoteSelection`). The folder is left out of the Notes tab's folders.
struct InboxScreen: View {
    @Environment(PhoneVault.self) private var vault
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        @Bindable var vault = vault
        if vault.url == nil {
            NavigationStack { NeedsVault() }
        } else if let place = vault.state.inbox.place {
            NavigationSplitView(preferredCompactColumn: $column) {
                NoteListScreen(place: place, groups: vault.inboxGroups, selection: $vault.inboxNoteSelection)
            } detail: {
                NoteDetail(id: vault.inboxNoteSelection)
            }
            .onAppear { if vault.inboxNoteSelection != nil { column = .detail } }      // a note chosen before the tab was first shown (a search)
            .onChange(of: vault.inboxNoteSelection) { _, id in if id != nil { column = .detail } }      // a note opened from elsewhere (a search)
        } else {
            NavigationStack {
                ContentUnavailableView("No inbox folder", systemImage: "tray", description: Text("Choose one in NoahOS's Settings on the Mac, under General."))
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
