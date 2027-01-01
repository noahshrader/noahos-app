import SwiftUI

/// The Settings window (⌘,): one section for each feature that has settings.
struct SettingsView: View {
    /// The window is this tall however many sections there are: what does not fit scrolls.
    private static let height: CGFloat = 640

    @Environment(WorkspaceStore.self) private var store
    @Environment(DailiesModel.self) private var dailies

    var body: some View {
        Form {
            if store.workspaceURL == nil { Section { Text("Open a workspace to change these settings.").foregroundStyle(.secondary) } }
            GeneralSettingsSection(workspace: store)
            InboxSettingsSection(workspace: store)
            PlannerSettingsSection(workspace: store, didEnable: dailies.rollSoon)
            TimelineSettingsSection(workspace: store)
            GranolaSettingsSection()
            MCPSettingsSection()
            CloudSettingsSection()
            CareerSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 520, height: Self.height)
    }
}
