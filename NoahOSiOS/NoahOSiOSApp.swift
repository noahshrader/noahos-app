import SwiftUI

/// The iPhone and iPad app: the notes of the vault folder in iCloud Drive, and the Mac's right sidebar views (Tasks,
/// the Feed) as tabs beside them.
@main struct NoahOSiOSApp: App {
    @State private var vault: PhoneVault
    @State private var tasks = TasksModel.makeDefault()
    /// The phone's side of the cloud copy (`PhoneCloud`), kept for the app's life.
    private let cloud: PhoneCloud?

    init() {
        PhoneChrome.apply(.phone())      // the badges; the theme's bars once the vault has said which
        let vault = PhoneVault()
        _vault = State(initialValue: vault)
        #if DEBUG
        cloud = LaunchArguments.value(after: "-devVault") == nil ? PhoneCloud(vault: vault) : nil      // a disposable vault is never copied to the person's cloud
        #else
        cloud = PhoneCloud(vault: vault)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            PhoneTabs()
                .environment(vault)
                .environment(tasks)
                .usesPhoneAppearance(of: vault)
                .background { TaskSuggestionsFeed(vault: vault, tasks: tasks) }
                #if DEBUG
                .runsDebugScenarios(vault: vault, tasks: tasks)
                #endif
        }
    }
}
