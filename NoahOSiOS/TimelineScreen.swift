import SwiftUI

/// The Timeline, in More (with the planner on): the tunnel of the pictures in the daily notes (`TimelinePage`). A
/// picture tapped opens the note it is in, in the Planner, where the daily notes are.
struct TimelineScreen: View {
    @Environment(PhoneVault.self) private var vault
    /// Opens the note (its path in the vault) that a picture is in.
    let open: (String) -> Void

    var body: some View {
        TimelinePage(source: TimelineSource(root: vault.vaultURL, index: vault.index, state: vault.state), isCompact: true, background: Color(.systemBackground), open: open)
            .navigationTitle("Timeline")
            .navigationBarTitleDisplayMode(.inline)
    }
}
