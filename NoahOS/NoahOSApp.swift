import SwiftUI

@main struct NoahOSApp: App {
    @State private var store: VaultStore
    @State private var tasks = TasksModel.makeDefault()
    @State private var granola: GranolaModel
    @AppStorage(WindowLayout.sidebarVisible) private var sidebarVisible = true
    @AppStorage(WindowLayout.rightSidebarVisible) private var rightSidebarVisible = false

    init() {
        let store = VaultStore()
        _store = State(initialValue: store)
        _granola = State(initialValue: GranolaModel.makeDefault(store: store))
    }

    private var canEdit: Bool { store.editor?.status == .ready }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .environment(tasks)
                .environment(granola)
                .task { granola.vaultOpened() }
                .onChange(of: store.vaultURL) { granola.vaultOpened() }
        }
        .windowStyle(.hiddenTitleBar)   // no toolbar: the headers are drawn in the window, and a toolbar would take the clicks in their strip
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Note") { store.newNote() }
                    .keyboardShortcut("n")
                    .disabled(store.vaultURL == nil)
                Button("New Folder…") { store.beginNewFolder(in: store.currentFolder) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.vaultURL == nil)
                Button("Open Daily Note") { store.openDailyNote() }
                    .keyboardShortcut("d")
                    .disabled(store.vaultURL == nil)
                Divider()
                Button("Open Vault Folder…") { store.isPickingFolder = true }
                    .keyboardShortcut("o")
                Button("Reload Vault") { store.reload() }
                    .keyboardShortcut("r")
                    .disabled(store.vaultURL == nil)
            }
            CommandGroup(replacing: .sidebar) {
                Button(sidebarVisible ? "Hide Sidebar" : "Show Sidebar") { sidebarVisible.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                    .disabled(store.vaultURL == nil)
                Button(rightSidebarVisible ? "Hide Right Sidebar" : "Show Right Sidebar") { rightSidebarVisible.toggle() }
                    .keyboardShortcut("0", modifiers: [.command, .option])
                    .disabled(store.vaultURL == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { Task { await store.editor?.save() } }
                    .keyboardShortcut("s")
                    .disabled(!canEdit)
            }
            CommandMenu("Note") {
                Button(store.noteSelection.map(store.isPinned) == true ? "Unpin Note" : "Pin Note") { if let id = store.noteSelection { store.togglePin(id) } }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(store.noteSelection == nil)
                Button("Rename…") { if let id = store.noteSelection { store.beginRename(id) } }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(store.noteSelection == nil)
                Button("Move to Trash") { if let id = store.noteSelection { store.trash(id) } }
                    .disabled(store.noteSelection == nil)
                Divider()
                Button("Open Link") { store.editor?.followLinkAtCaret() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canEdit)
                Button("Search Notes") { store.presentSearch() }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(store.vaultURL == nil)
            }
            CommandMenu("Format") {
                FormatMenu(editor: store.editor, shortcuts: true)
                    .disabled(!canEdit)
            }
        }

        Settings {
            SettingsView()
                .environment(store)
                .environment(granola)
        }
    }
}
