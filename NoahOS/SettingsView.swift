import SwiftUI

/// The Settings window (⌘,): one section for each feature that has settings.
struct SettingsView: View {
    var body: some View {
        Form {
            DailiesSettingsSection()
            GranolaSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}
