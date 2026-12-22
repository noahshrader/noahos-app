import SwiftUI

/// The Planner tab (a notebook): the planner folder, with the years in it (`FolderTab`, as the Inbox's is of its folder). It opens on the folder's list, which
/// has the day's note first (`NoteListScreen`, `VaultState.dailyNoteListed`) and nothing open; the tab goes no further out than the planner folder. Like the
/// other tabs it keeps where the person was in it (`PhoneVault.plannerTab`) while they are in the others. A tab while dailies are enabled; the notes are made on
/// the Mac (`DailiesModel`) and arrive with the vault, so until the planner folder is there it says so.
struct PlannerScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        if vault.vaultURL == nil {
            NavigationStack { NeedsVault() }
        } else if let folder = vault.plannerFolderNode?.id {
            @Bindable var vault = vault
            FolderTab(root: folder, folder: $vault.plannerTab.folder, note: $vault.plannerTab.note)
        } else {
            NavigationStack {
                ContentUnavailableView("No planner yet", systemImage: Planner.symbol,
                                       description: Text("Each day's note is made on the Mac, in the planner folder, and comes here with the vault."))
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
