import SwiftUI

@main struct NoahOSApp: App {
    @State private var store: WorkspaceStore
    @State private var tasks = NoahOSApp.makeTasks()
    @State private var granola: GranolaModel
    @State private var dailies: DailiesModel
    @State private var mcp: MCPModel
    @State private var cloud: CloudModel
    @State private var career: CareerModel
    @AppStorage(WindowLayout.sidebarVisible) private var sidebarVisible = true
    @AppStorage(WindowLayout.rightSidebarVisible) private var rightSidebarVisible = false

    /// `-devTasks` (Debug builds) runs the Tasks scenario; otherwise the model every build uses.
    private static func makeTasks() -> TasksModel {
        #if DEBUG
        if CommandLine.arguments.contains("-devTasks") { return TasksModel.makeScenarioModel() }
        if CommandLine.arguments.contains("-devTaskClicks") { return TasksModel.makeClickScenarioModel() }
        #endif
        return TasksModel.makeDefault()
    }

    init() {
        let store = WorkspaceStore()
        _store = State(initialValue: store)
        _granola = State(initialValue: GranolaModel.makeDefault(store: store))
        _dailies = State(initialValue: DailiesModel(store: store))
        _mcp = State(initialValue: MCPModel(store: store))
        let cloud = NoahOSApp.makeCloud(store: store)
        _cloud = State(initialValue: cloud)
        _career = State(initialValue: CareerModel(store: store, cloud: cloud))
    }

    /// `-devCloudLive`, `-devCloud` and a disposable workspace (Debug builds) give the in-memory or the scenario's cloud; otherwise the person's own.
    private static func makeCloud(store: WorkspaceStore) -> CloudModel {
        #if DEBUG
        // A cloud check never lets the app's own model reach the person's Keychain or server while it runs.
        if CommandLine.arguments.contains("-devCloudLive"), let live = CloudModel.makeLive(store: store) { return live }
        // A disposable workspace (`-devWorkspace`) is never copied to the person's cloud, as the phone's is not: its notes would be added to the copy and every note of the workspace the person
        // keeps would look removed. It gets the in-memory server, as `-devCloud` does.
        if CommandLine.arguments.contains("-devCloud") || LaunchArguments.value(after: "-devWorkspace") != nil {
            return CloudModel.makeDebug(store: store, server: DebugCloudServer())
        }
        #endif
        return CloudModel(store: store)
    }

    /// The note of the focused window: the main window's open note, or a note window's. The Note and Format menus act on it.
    @FocusedValue(\.noteEditor) private var focusedEditor
    private var canEdit: Bool { focusedEditor?.status == .ready }

    /// A find command for the text view that has the keyboard (the system's find bar answers it, by the item's tag, as it would a menu's).
    private func find(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(tasks)
                .environment(granola)
                .environment(career)      // the Feed's Career Discovery row and page read it
                .background { TaskSuggestionsFeed(workspace: store, tasks: tasks) }
                .task { granola.workspaceOpened(); dailies.rollSoon(); mcp.workspaceOpened(); cloud.workspaceOpened(); career.refresh() }
                .onChange(of: store.workspaceURL) { granola.workspaceOpened(); dailies.rollSoon(); mcp.workspaceOpened(); cloud.workspaceOpened(); career.refresh() }
                .onChange(of: store.state.mcp) { mcp.settingsChanged(); cloud.settingsChanged() }
                .onChange(of: store.state.career) { career.settingsChanged() }
                .onReceive(NotificationCenter.default.publisher(for: PlatformApp.didBecomeActive)) { _ in career.refreshStatus() }
                #if DEBUG
                .task { if CommandLine.arguments.contains("-devCareerPage") { career.prepareDebugPage(store: store) } }
                #endif
        }
        .windowStyle(.hiddenTitleBar)   // no toolbar: the headers are drawn in the window, and a toolbar would take the clicks in their strip
        .defaultSize(width: 1180, height: 740)

        // A note in a window of its own (double-click it in the list), named by the token `WorkspaceStore.windowToken(for:)` made for it.
        WindowGroup("Note", id: NoteWindow.id, for: UUID.self) { $token in
            if let token {
                NoteWindow(token: token)
                    .environment(store)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: NoteWindow.minWidth, height: 600)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Note") { store.newNote() }
                    .keyboardShortcut("n")
                    .disabled(store.workspaceURL == nil || !store.canAddHere)
                Button("New Folder") { store.beginNewFolder() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.workspaceURL == nil || !store.canAddFolder)
                Button("Open Daily Note") { store.openDailyNote() }
                    .keyboardShortcut("d")
                    .disabled(store.workspaceURL == nil)
                Divider()
                Button("Open Workspace Folder…") { store.isPickingFolder = true }
                    .keyboardShortcut("o")
                Button("Reload Workspace") { store.reload() }
                    .keyboardShortcut("r")
                    .disabled(store.workspaceURL == nil)
            }
            // Find in the note being written: the text view's own find bar, which the menu's items open and step through (the workspace's search is Note, Search Notes).
            CommandGroup(after: .textEditing) {
                Menu("Find") {
                    Button("Find…") { find(.showFindInterface) }.keyboardShortcut("f")
                    Button("Find Next") { find(.nextMatch) }.keyboardShortcut("g")
                    Button("Find Previous") { find(.previousMatch) }.keyboardShortcut("g", modifiers: [.command, .shift])
                    Button("Use Selection for Find") { find(.setSearchString) }.keyboardShortcut("e")
                }
                .disabled(focusedEditor == nil)
            }
            CommandGroup(replacing: .sidebar) {
                Button(sidebarVisible ? "Hide Sidebar" : "Show Sidebar") { sidebarVisible.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                    .disabled(store.workspaceURL == nil)
                Button(rightSidebarVisible ? "Hide Right Sidebar" : "Show Right Sidebar") { rightSidebarVisible.toggle() }
                    .keyboardShortcut("0", modifiers: [.command, .option])
                    .disabled(store.workspaceURL == nil)
                Divider()
                Button("Enter Full Screen") { NSApp.keyWindow?.toggleFullScreen(nil) }      // the standard item, which a window with no title bar does not get by itself
                    .keyboardShortcut("f", modifiers: [.command, .control])
            }
            CommandGroup(replacing: .saveItem) {
                // The standard File commands this group stands in for: closing the window in front, as every Mac app does, and all of them.
                Button("Close") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w")
                Button("Close All") { NSApp.windows.filter(\.isVisible).forEach { $0.performClose(nil) } }
                    .keyboardShortcut("w", modifiers: [.command, .option])
                Divider()
                // ⌘S searches, as the Note menu's item does with ⌥⌘F (a note is saved as it is typed; Save here writes it at once)
                Button("Search Notes") { store.presentSearch() }
                    .keyboardShortcut("s")
                    .disabled(store.workspaceURL == nil)
                Button("Save") { Task { await focusedEditor?.save() } }
                    .disabled(!canEdit)
                Divider()
                // the note being written, as a PDF: the menu's own place for it, with the text's menu and a note's in the list
                Button(NotePDF.menuTitle) { if let id = focusedEditor?.noteID { store.exportPDF(of: id) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(focusedEditor == nil)
            }
            CommandMenu("Note") {
                Button(focusedEditor.map { store.isPinned($0.noteID) } == true ? "Unpin Note" : "Pin Note") { if let id = focusedEditor?.noteID { store.togglePin(id) } }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(focusedEditor == nil)
                Button("Rename…") { if let id = focusedEditor?.noteID { store.beginRename(id) } }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(focusedEditor == nil)
                Button("Clean Up Formatting") { if let id = focusedEditor?.noteID { store.cleanUpFormatting(id) } }
                    .disabled(focusedEditor == nil)
                Button("Delete") { if let id = focusedEditor?.noteID { store.trash(id) } }
                    .disabled(focusedEditor == nil)
                Divider()
                Button("Open Link") { focusedEditor?.followLinkAtCaret() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canEdit)
                Button("Search Notes") { store.presentSearch() }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(store.workspaceURL == nil)
            }
            CommandMenu("Format") {
                FormatMenu(editor: focusedEditor, shortcuts: true)
                    .disabled(!canEdit)
            }
        }

        Settings {
            SettingsView()
                .usesAppearanceSetting()
                .environment(store)
                .environment(granola)
                .environment(dailies)
                .environment(mcp)
                .environment(cloud)
                .environment(career)
        }
    }
}
