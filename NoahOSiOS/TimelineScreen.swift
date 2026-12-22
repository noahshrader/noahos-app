import SwiftUI

/// The planner folder's Timeline, pushed from its list: the tunnel of the pictures in the daily notes (`TimelinePage`), with the way back to the list. A
/// picture tapped opens the note it is in, which ends the Timeline.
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
