import SwiftUI

/// The Scratchpad, in the last tab: the note itself, open as soon as the tab is, under a title of the screen's own as large as the other tabs', which scrolls with the text and
/// is in line with it (`NoteEditorScreen.screenTitle`; the note's name is not shown or edited here). The Mac makes the note (`VaultStore.ensureScratchpad`); until it has,
/// there is nothing here to write in, and the phone does not make one of its own, which iCloud would then have twice.
struct ScratchpadScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        NavigationStack {
            if vault.vaultURL == nil {
                NeedsVault()
            } else if let note = Scratchpad.note(in: vault.index) {
                NoteEditorScreen(note: note, screenTitle: Scratchpad.name)
            } else {
                ContentUnavailableView("No Scratchpad Yet", systemImage: Scratchpad.symbol, description: Text("NoahOS on the Mac makes it, at the top of the vault."))
                    .navigationTitle(Scratchpad.name)
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
