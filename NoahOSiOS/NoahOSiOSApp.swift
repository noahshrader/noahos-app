import SwiftUI

/// The iPhone and iPad app: the notes of the vault folder in iCloud Drive, and the Mac's right sidebar views (Tasks,
/// the Feed) as tabs beside them.
@main struct NoahOSiOSApp: App {
    @State private var vault = PhoneVault()
    @State private var tasks = TasksModel.makeDefault()

    init() {
        // The caret is the text's colour, not the app's blue, in every text view and field (the selection, which UIKit draws in the same tint, goes with it).
        UITextView.appearance().tintColor = .label
        UITextField.appearance().tintColor = .label
    }

    var body: some Scene {
        WindowGroup {
            PhoneTabs()
                .environment(vault)
                .environment(tasks)
                .environment(\.typography, .phone)
                #if DEBUG
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-devTaskTitle") { await TaskTitleScenario.run(tasks: tasks) }
                    guard let path = LaunchArguments.value(after: "-devVault") else { return }
                    if ProcessInfo.processInfo.arguments.contains("-devEdit") { await EditScenario.run(vault: vault, vaultRoot: URL(fileURLWithPath: path)) }
                    if ProcessInfo.processInfo.arguments.contains("-devPhoneOps") { await PhoneOperationScenario.run(vault: vault, vaultRoot: URL(fileURLWithPath: path)) }
                    if ProcessInfo.processInfo.arguments.contains("-devTables") { await TableScenario.run(vaultRoot: URL(fileURLWithPath: path)) }
                    if ProcessInfo.processInfo.arguments.contains("-devTableScroll") { await TableScrollScenario.run() }
                }
                #endif
        }
    }
}
