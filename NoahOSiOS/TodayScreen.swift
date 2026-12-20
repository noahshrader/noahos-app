import SwiftUI

/// The Today tab (the calendar): the year's folder (`FolderTab`, as the Inbox's is of its folder), opened on the current day's note. Back from the note
/// is the folder's notes, and the tab goes no further out than the folder. Each time the tab is chosen it is opened on today's note again, whatever was
/// open in it (`PhoneVault.showToday`), and after midnight it is on the next day's. A tab while dailies are enabled; the notes are made on the Mac
/// (`DailiesModel`) and arrive with the vault, so until the year's folder is there it says so.
struct TodayScreen: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        if vault.url == nil {
            NavigationStack { NeedsVault() }
        } else {
            TimelineView(.everyMinute) { context in
                Group {
                    if let folder = vault.todayFolder(on: context.date) {
                        FolderTab(root: folder, folder: $vault.todayTab.folder, note: $vault.todayTab.note)
                            .id(vault.todayVisit)      // made new each time the tab is shown
                    } else {
                        NavigationStack {
                            ContentUnavailableView("No note for today yet", systemImage: "calendar",
                                                   description: Text("Each day's note is made on the Mac, and comes here with the vault."))
                                .toolbar { SearchToolbarItem() }
                        }
                    }
                }
                .task(id: vault.todayNote(on: context.date)?.id) { vault.showToday(on: context.date) }      // the tab is made, or the note is (it arrives with the vault), or the day is over
            }
        }
    }
}
