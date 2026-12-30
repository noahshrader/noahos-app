import SwiftUI

/// The Scratchpad, in More (`MoreScreen`, chosen in its menu): the note itself, under a title of the screen's own as large as the tabs', which scrolls with the text and
/// is in line with it (`NoteEditorScreen.screenTitle`; the note's name is not shown or edited here). The Mac makes the note (`WorkspaceStore.ensureScratchpad`); until it has,
/// there is nothing here to write in, and the phone does not make one of its own, which iCloud would then have twice.
struct ScratchpadScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace

    var body: some View {
        NavigationStack {
            Group {
                if workspace.workspaceURL == nil {
                    NeedsWorkspace()
                } else if let note = Scratchpad.note(in: workspace.index) {
                    NoteEditorScreen(note: note, screenTitle: Scratchpad.name)
                } else {
                    EmptyState("No Scratchpad Yet", systemImage: Scratchpad.symbol) { Text("NoahOS on the Mac makes it, at the top of the workspace.") }
                        .navigationTitle(Scratchpad.name)
                        .toolbar { SearchToolbarItem() }
                }
            }
            .paperPage()
        }
    }
}
