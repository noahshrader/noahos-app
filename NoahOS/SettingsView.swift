import SwiftUI

/// The Settings window (⌘,): one section for each feature that has settings.
struct SettingsView: View {
    /// The window is this tall however many sections there are: what does not fit scrolls.
    private static let height: CGFloat = 640

    @Environment(VaultStore.self) private var store
    @Environment(DailiesModel.self) private var dailies

    var body: some View {
        Form {
            if store.vaultURL == nil { Section { Text("Open a vault to change these settings.").foregroundStyle(.secondary) } }
            GeneralSettingsSection(vault: store)
            InboxSettingsSection(vault: store)
            PlannerSettingsSection(vault: store, didEnable: dailies.rollSoon) { selection, choose in
                LabeledContent("Day Template") { NotePickerButton(selection: selection, choose: choose) }
            }
            TimelineSettingsSection(vault: store)
            GranolaSettingsSection()
            MCPSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 520, height: Self.height)
    }
}
