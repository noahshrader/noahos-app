import SwiftUI

@main struct NoahOSApp: App {
    @State private var store = VaultStore()

    private var canEdit: Bool { store.editor?.status == .ready }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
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
                Button("Search Notes") { store.searchFocusRequests += 1 }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(store.vaultURL == nil)
            }
            CommandMenu("Format") {
                Group {
                    Button("Bold") { store.editor?.toggle(.bold) }.keyboardShortcut("b")
                    Button("Italic") { store.editor?.toggle(.italic) }.keyboardShortcut("i")
                    Button("Strikethrough") { store.editor?.toggle(.strike) }.keyboardShortcut("x", modifiers: [.command, .shift])
                    Button("Code") { store.editor?.toggle(.code) }.keyboardShortcut("m", modifiers: [.command, .shift])
                    Divider()
                    Button("Heading 1") { store.editor?.toggle(.heading(1)) }.keyboardShortcut("1", modifiers: [.command, .option])
                    Button("Heading 2") { store.editor?.toggle(.heading(2)) }.keyboardShortcut("2", modifiers: [.command, .option])
                    Button("Heading 3") { store.editor?.toggle(.heading(3)) }.keyboardShortcut("3", modifiers: [.command, .option])
                    Divider()
                    Button("Bulleted List") { store.editor?.toggle(.bullet) }.keyboardShortcut("7", modifiers: [.command, .shift])
                    Button("Numbered List") { store.editor?.toggle(.numbered) }.keyboardShortcut("9", modifiers: [.command, .shift])
                    Button("Checklist") { store.editor?.toggle(.task) }.keyboardShortcut("l", modifiers: [.command, .shift])
                    Button("Mark as Checked") { store.editor?.toggleChecked() }.keyboardShortcut("u", modifiers: [.command, .shift])
                }
                .disabled(!canEdit)
            }
        }
    }
}
