import SwiftUI

/// The planner: its folder, with the years in it, in a tab of its own between Home and Notes (`FolderTabScreen`, `PhoneWorkspace.plannerTab`), which opens in the notes of the
/// folder. The folder is left out of the Notes tab's folders (`PhoneWorkspace.sidebarFolders`). The tab is there while dailies are kept; until the Mac has made the folder, it says so.
struct PlannerScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace

    var body: some View {
        @Bindable var workspace = workspace
        FolderTabScreen(folder: workspace.plannerFolderNode, place: $workspace.plannerTab) {
            EmptyState("No Planner Yet", systemImage: Planner.folderSymbol) { Text("NoahOS on the Mac makes it with the first daily note.") }
        }
    }
}
