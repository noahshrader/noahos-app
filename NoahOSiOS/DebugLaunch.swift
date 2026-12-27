#if DEBUG
import SwiftUI

extension View {
    /// Debug builds only. The scenarios the launch arguments ask for (`-devTaskTitle`, and, with `-devVault`, `-devTyping`, `-devEdit`, `-devScratchpadBar`, `-devCodeCopy`, `-devTapFocus`, `-devPictureMenu`, `-devPhoneOps`, `-devTables` and `-devTableScroll`), run
    /// once the app is up. `-devNavigation` is run by the tabs (it needs their navigation).
    func runsDebugScenarios(vault: PhoneVault, tasks: TasksModel) -> some View {
        task {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-devTaskTitle") { await TaskTitleScenario.run(tasks: tasks) }
            guard let path = LaunchArguments.value(after: "-devVault") else { return }
            let root = URL(fileURLWithPath: path)
            if arguments.contains("-devTyping") { await TypingScenario.run(vault: vault) }
            if arguments.contains("-devEdit") { await EditScenario.run(vault: vault, vaultRoot: root) }
            if arguments.contains("-devScratchpadBar") { await ScratchpadBarScenario.run() }
            if arguments.contains("-devCodeCopy") { await CodeCopyScenario.run() }
            if arguments.contains("-devTapFocus") { await TapFocusScenario.run() }
            if arguments.contains("-devPictureMenu") { await PictureMenuScenario.run(vaultRoot: root) }
            if arguments.contains("-devPhoneOps") { await PhoneOperationScenario.run(vault: vault, vaultRoot: root) }
            if arguments.contains("-devTables") { await TableScenario.run(vaultRoot: root) }
            if arguments.contains("-devTableScroll") { await TableScrollScenario.run() }
        }
    }

    /// Debug builds only. `-devDetails` brings up the first reminder's details (`-devLongTitle`: under a name of several lines), which a swipe does.
    func opensDebugReminderDetails(of tasks: TasksModel, in editing: Binding<Reminder?>) -> some View {
        task {
            guard CommandLine.arguments.contains("-devDetails") else { return }
            try? await Task.sleep(for: .seconds(1))
            guard var first = tasks.sections.flatMap(\.reminders).first else { return }
            if CommandLine.arguments.contains("-devLongTitle") { first.title = "A task whose name is long enough to take three lines of the sheet’s title, which must show whole" }
            editing.wrappedValue = first
        }
    }

    /// Debug builds only. Opens the planner folder's Timeline, or a new note, for a screenshot.
    func opensDebugPlannerViews(inPlanner: Bool, timeline: Binding<Bool>, newNote: @escaping @MainActor () -> Void) -> some View {
        task {
            if CommandLine.arguments.contains("-devTimeline") && inPlanner { timeline.wrappedValue = true }
            if CommandLine.arguments.contains("-devNewNote") { newNote() }      // the note a New Note makes
        }
    }

    /// Debug builds only. Opens This Week (`-devFocus`), Progress (`-devProgress`) or the day's note (`-devDayCard`), from the cards at the top of the Notes list, for a screenshot.
    func opensDebugCards(progress: Binding<GoalsPage.Part?>, day: @escaping @MainActor () async -> Void) -> some View {
        task {
            if CommandLine.arguments.contains("-devDayCard") { await day() }
            if CommandLine.arguments.contains("-devFocus") { progress.wrappedValue = .focus }
            if CommandLine.arguments.contains("-devProgress") { progress.wrappedValue = .rest }
        }
    }
}

extension PhoneVault {
    /// Debug builds only. `-devVault <folder>` opens a folder without the picker, and `-devFolder <path>`, `-devNote <path>` (`-devInboxNote` in the Inbox tab) and
    /// `-devSearch <text>` (an empty text is the search page, as it is when tapped) start in a place in it, for the simulator. `-devRemember` keeps the folder as the
    /// vault to open next time. `-devRenameFolder old:new`, `-devMoveNote note:into` and `-devMoveFolder folder:into` (empty for the top level) do that two seconds
    /// after launch, as the person would with a tap, and `-devShowSearch` taps the search field then. Compiled out of Release builds.
    func openDebugLaunchVault() -> Bool {
        guard let path = LaunchArguments.value(after: "-devVault") else { return false }
        BenchVault.generateIfRequested(at: URL(fileURLWithPath: path))
        open(URL(fileURLWithPath: path), scopeStarted: false, remembering: ProcessInfo.processInfo.arguments.contains("-devRemember"))
        if let folder = LaunchArguments.value(after: "-devFolder") { sidebarSelection = .folder(folder) }
        if let note = LaunchArguments.value(after: "-devNote") { noteSelection = note }
        if let note = LaunchArguments.value(after: "-devInboxNote") { inboxTab.note = note }
        if let text = LaunchArguments.value(after: "-devSearch") { beginSearch(); searchText = text }
        launchAction("-devRenameFolder") { self.renameFolder($0, to: $1) }
        launchAction("-devMoveNote") { self.moveNote($0, into: $1) }
        launchAction("-devMoveFolder") { self.moveFolder($0, into: $1) }
        if LaunchArguments.value(after: "-devShowSearch") != nil { Task { try? await Task.sleep(for: .seconds(2)); beginSearch() } }
        return true
    }

    /// `flag first:second` does `action(first, second)` two seconds after launch.
    private func launchAction(_ flag: String, _ action: @escaping (String, String) -> Void) {
        guard let value = LaunchArguments.value(after: flag), let colon = value.firstIndex(of: ":") else { return }
        Task { try? await Task.sleep(for: .seconds(2)); action(String(value[..<colon]), String(value[value.index(after: colon)...])) }
    }
}
#endif
