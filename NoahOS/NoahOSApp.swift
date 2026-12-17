import SwiftUI

@main struct NoahOSApp: App {
    @State private var store = VaultStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Vault Folder…") { store.isPickingFolder = true }
                    .keyboardShortcut("o")
                Button("Reload Vault") { store.reload() }
                    .keyboardShortcut("r")
                    .disabled(store.vaultURL == nil)
            }
        }
    }
}
