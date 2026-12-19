import SwiftUI

/// The iPhone and iPad app: the notes of the vault folder in iCloud Drive, and Home (the goals) and the Mac's right sidebar views (Tasks,
/// the Feed) as tabs beside them.
@main struct NoahOSiOSApp: App {
    @State private var vault = PhoneVault()
    @State private var tasks = TasksModel.makeDefault()

    var body: some Scene {
        WindowGroup {
            PhoneTabs()
                .environment(vault)
                .environment(tasks)
                .environment(\.typography, .phone)
                #if DEBUG
                .task { if let path = PhoneVault.launchValue("-devVault"), ProcessInfo.processInfo.arguments.contains("-devEdit") { await EditScenario.run(vault: vault, vaultRoot: URL(fileURLWithPath: path)) } }
                #endif
        }
    }
}
