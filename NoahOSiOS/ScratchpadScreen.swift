import SwiftUI

/// The Scratchpad, in the last tab: the note itself, open as soon as the tab is, under a title of the tab's own, as the other tabs have (the note's name is not
/// shown or edited here), which scrolls with the text. The Mac makes the note (`VaultStore.ensureScratchpad`); until it has,
/// there is nothing here to write in, and the phone does not make one of its own, which iCloud would then have twice.
struct ScratchpadScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        NavigationStack {
            if vault.url == nil {
                NeedsVault()
            } else if let note = Scratchpad.note(in: vault.index) {
                NoteEditorScreen(note: note, screenTitle: Scratchpad.name).id(note.id)      // as in the other tabs: a note of its own for each note
            } else {
                ContentUnavailableView("No Scratchpad yet", systemImage: Scratchpad.symbol, description: Text("NoahOS on the Mac makes it, at the top of the vault."))
                    .navigationTitle(Scratchpad.name)
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
