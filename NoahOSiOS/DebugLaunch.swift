#if DEBUG
import Foundation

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
