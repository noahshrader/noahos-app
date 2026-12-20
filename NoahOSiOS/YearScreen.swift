import SwiftUI

/// A shortcut to the year's folder, the current year's: its notes, with no folders listed (`FolderTab`, `PhoneVault.yearTab`). A tab only while dailies
/// are kept and the folder has a note; the folder is in the planner folder too, in the Notes tab, with its folders.
struct YearScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        if vault.url == nil {
            NavigationStack { NeedsVault() }
        } else if let year = vault.yearPlace?.folderPath {
            FolderTab(root: year, listsFolders: false, folder: $vault.yearTab.folder, note: $vault.yearTab.note)
        } else {
            NavigationStack {
                ContentUnavailableView("No folder for this year yet", systemImage: "calendar")
                    .toolbar { SearchToolbarItem() }
            }
        }
    }
}
