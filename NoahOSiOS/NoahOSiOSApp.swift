import SwiftUI

/// Phase 5.1: the iPhone and iPad app opens the vault folder in iCloud Drive and lists its notes. Reading and editing come next.
@main struct NoahOSiOSApp: App {
    @State private var vault = PhoneVault()

    var body: some Scene {
        WindowGroup {
            VaultRootView()
                .environment(vault)
        }
    }
}
