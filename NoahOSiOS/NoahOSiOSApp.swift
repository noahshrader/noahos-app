import SwiftUI

/// The iPhone and iPad app: the notes of the workspace folder in iCloud Drive, and the Mac's right sidebar views (Tasks,
/// the Feed) as tabs beside them.
@main struct NoahOSiOSApp: App {
    @State private var workspace: PhoneWorkspace
    @State private var tasks = TasksModel.makeDefault()
    /// The phone's side of the cloud copy (`PhoneCloud`), kept for the app's life.
    private let cloud: PhoneCloud?

    init() {
        PhoneChrome.apply(.phone())      // the badges; the theme's bars once the workspace has said which
        let workspace = PhoneWorkspace()
        _workspace = State(initialValue: workspace)
        #if DEBUG
        cloud = LaunchArguments.value(after: "-devWorkspace") == nil ? PhoneCloud(workspace: workspace) : nil      // a disposable workspace is never copied to the person's cloud
        #else
        cloud = PhoneCloud(workspace: workspace)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            PhoneTabs()
                .environment(workspace)
                .environment(tasks)
                .usesPhoneAppearance(of: workspace)
                .background { TaskSuggestionsFeed(workspace: workspace, tasks: tasks) }
                #if DEBUG
                .runsDebugScenarios(workspace: workspace, tasks: tasks)
                #endif
        }
    }
}
