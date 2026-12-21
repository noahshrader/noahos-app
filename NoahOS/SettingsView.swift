import SwiftUI

/// The Settings window (⌘,): one section for each feature that has settings.
struct SettingsView: View {
    /// The window is this tall however many sections there are: what does not fit scrolls.
    private static let height: CGFloat = 640

    var body: some View {
        Form {
            GeneralSettingsSection()
            InboxSettingsSection()
            DailiesSettingsSection()
            TimelineSettingsSection()
            GranolaSettingsSection()
            MCPSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 520, height: Self.height)
    }
}
