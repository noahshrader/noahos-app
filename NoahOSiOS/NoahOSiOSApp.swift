import SwiftUI

/// The iPhone and iPad app: the notes of the workspace folder in iCloud Drive, and the Mac's right sidebar views (Tasks,
/// the Feed) as tabs beside them.
@main struct NoahOSiOSApp: App {
    @State private var workspace: PhoneWorkspace
    @State private var tasks = TasksModel.makeDefault()
    /// Career Discovery's page and badge (`CareerFeed`), read from the cloud.
    @State private var career: CareerFeed
    /// The phone's side of the cloud copy (`PhoneCloud`), kept for the app's life.
    private let cloud: PhoneCloud?

    init() {
        PhoneChrome.apply(.phone())      // the badges; the theme's bars once the workspace has said which
        let workspace = PhoneWorkspace()
        _workspace = State(initialValue: workspace)
        _career = State(initialValue: CareerFeed.forPhone(workspace))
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
                .environment(career)
                .usesPhoneAppearance(of: workspace)
                .background { TaskSuggestionsFeed(workspace: workspace, tasks: tasks) }
                #if DEBUG
                .runsDebugScenarios(workspace: workspace, tasks: tasks)
                .task {      // `-devCareerPage` (with `-devWorkspace` and `-devTab feed`): the Feed's Career Discovery page over invented roles, for the simulator
                    guard CommandLine.arguments.contains("-devCareerPage") else { return }
                    workspace.updateState { $0.career.enabled = true }
                    UserDefaults.standard.set(Feed.careerTag, forKey: "feedTopic")
                    career.useOfflineRoles(DebugCareerRoles.sample, status: DebugCareerRoles.status)
                }
                #endif
        }
    }
}
