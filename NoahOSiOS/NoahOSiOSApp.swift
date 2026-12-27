import SwiftUI

/// The iPhone and iPad app: the notes of the vault folder in iCloud Drive, and the Mac's right sidebar views (Tasks,
/// the Feed) as tabs beside them.
@main struct NoahOSiOSApp: App {
    @State private var vault = PhoneVault()
    @State private var tasks = TasksModel.makeDefault()

    init() { PhoneTabs.styleBadges() }

    var body: some Scene {
        WindowGroup {
            PhoneTabs()
                .environment(vault)
                .environment(tasks)
                .environment(\.typography, .phone)
                #if DEBUG
                .runsDebugScenarios(vault: vault, tasks: tasks)
                #endif
        }
    }
}
