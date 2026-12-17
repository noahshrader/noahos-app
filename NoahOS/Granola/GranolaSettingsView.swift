import SwiftUI

/// The Settings window (⌘,). Granola is its only section so far.
struct SettingsView: View {
    var body: some View {
        Form { GranolaSettingsSection() }
            .formStyle(.grouped)
            .frame(width: 520)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Granola: turn the sync on, connect the account, sync by hand, and choose how often, how far back, and where the notes go.
struct GranolaSettingsSection: View {
    @Environment(GranolaModel.self) private var model

    var body: some View {
        Section {
            Text("Each Granola meeting you recorded becomes its own note in the meetings folder, with its summary, transcript and shared-screen screenshots. Syncing again refreshes a note in place, so it is safe to run repeatedly.")
                .font(.callout).foregroundStyle(.secondary)

            Toggle("Enable Granola sync", isOn: Binding(get: { model.settings.enabled }, set: { model.setEnabled($0) }))
                .disabled(!model.hasVault)

            LabeledContent("Connection") { connection }

            LabeledContent("Sync") {
                HStack(spacing: 8) {
                    if model.isSyncing { ProgressView().controlSize(.small) }
                    Button("Sync Now") { Task { await model.syncNow() } }
                        .disabled(!model.canSync)
                }
            }
            if let last = model.lastSync { lastSync(last) }

            Picker("Auto-sync interval", selection: Binding(get: { model.settings.interval }, set: { model.setInterval($0) })) {
                ForEach(GranolaSyncInterval.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!model.hasVault)

            Picker("Sync time range", selection: Binding(get: { model.settings.timeRange }, set: { model.setTimeRange($0) })) {
                ForEach(GranolaTimeRange.allCases) { Text($0.title).tag($0) }
            }
            .disabled(!model.hasVault)

            Picker("Meetings folder", selection: Binding(get: { model.chosenFolder }, set: { model.setMeetingsFolder($0) })) {
                ForEach(model.folderChoices, id: \.self) { Text($0).tag($0) }
            }
            .disabled(!model.hasVault)

            if !model.hasVault { Text("Open a vault to change these settings.").font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Granola")
        }
    }

    @ViewBuilder private var connection: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 8) {
                if model.isConnecting { ProgressView().controlSize(.small) }
                Button(model.connection == .connected ? "Reconnect" : "Connect") { Task { await model.connect() } }
                    .disabled(model.isConnecting)
                Button("Disconnect") { model.disconnect() }
                    .disabled(model.isConnecting || model.connection == .disconnected)
            }
            switch model.connection {
            case .connected:
                Text("Connected as \(model.accountLabel ?? "Granola")").foregroundStyle(.secondary)
            case .needsReconnect(let reason):
                Text(reason).foregroundStyle(.red).multilineTextAlignment(.trailing)
            case .disconnected:
                Text("Not connected").foregroundStyle(.secondary)
            }
            if let error = model.connectError { Text(error).foregroundStyle(.red).multilineTextAlignment(.trailing) }
        }
        .font(.callout)
    }

    private func lastSync(_ last: GranolaModel.LastSync) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Last synced \(last.date.formatted(.relative(presentation: .named)))")
            Text(last.message)
        }
        .font(.callout)
        .foregroundStyle(last.status == .error ? AnyShapeStyle(.red) : last.status == .warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}
