import SwiftUI

/// The cloud copy (Settings): turn it on (after seeing what it would copy), choose all folders or some, and see when it was last brought up to date. The workspace is
/// the original; the copy is what AI tools read when this Mac is off.
struct CloudSettingsSection: View {
    @Environment(CloudModel.self) private var model
    @Environment(WorkspaceStore.self) private var store
    @State private var confirmingOn = false
    @State private var preview = CloudScope.Preview()
    @State private var turningOff = false

    var body: some View {
        Section {
            Toggle("Keep a copy of my notes in the cloud", isOn: Binding(get: { model.isEnabled }, set: { on in
                if on { preview = model.preview(); confirmingOn = true } else { turningOff = true }
            }))
            .disabled(!model.hasWorkspace || !model.isConfigured)
            if !model.isConfigured { CloudConnectionFields() }
            else if model.isEnabled { status }
            scope
            if model.inboxIsLeftOut { inboxWarning }
            if model.isEnabled, model.isConfigured { contributionsSection }
            DisclosureGroup("Connection") { CloudConnectionFields() }
            if !model.isEnabled, model.isConfigured {
                Text("AI tools can read this copy when your Mac is off. Your workspace stays the original, and nothing is copied until you turn this on.")
                    .settingsNote()
            }
        } header: {
            Text("Cloud copy")
        }
        .confirmationDialog(confirmTitle, isPresented: $confirmingOn, titleVisibility: .visible) {
            Button("Copy \(preview.notes) Notes") { model.turnOn() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
        .confirmationDialog("Turn Off the Cloud Copy?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("Turn Off and Delete the Copy", role: .destructive) { model.turnOff(deletingCopy: true) }
            Button("Turn Off, Keep the Copy") { model.turnOff(deletingCopy: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your notes on this Mac and in iCloud are not changed either way. A copy that is kept goes on being read by AI tools, but is not updated, and what they add meanwhile waits in the cloud until you turn this on again.")
        }
    }

    // MARK: Pieces

    private var confirmTitle: String { "Copy \(preview.notes) notes to the cloud?" }

    private var confirmMessage: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(preview.bytes), countStyle: .file)
        let names = CloudFolderCount.list(preview.folders)
        return "\(size) from \(names.isEmpty ? "no folders" : names) will be stored in your private cloud database, so that AI tools can read them when this Mac is off. "
            + "Choose specific folders first if some should stay out (Meetings holds your meeting transcripts). Only notes AI tools may already read are copied."
    }

    @ViewBuilder private var status: some View {
        LabeledContent("Status") {
            if model.isSyncing { Text("Copying…").foregroundStyle(.secondary) }
            else if let last = model.lastSync { Text("Up to date, \(last.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary) }
            else { Text("Waiting").foregroundStyle(.secondary) }
        }
        if let report = model.report {
            Text("\(report.inScope) notes in the copy" + (report.unavailable > 0 ? ", \(report.unavailable) not on this Mac yet (iCloud)" : "")
                 + (report.tooLarge.isEmpty ? "" : ", \(report.tooLarge.count) too large to copy"))
                .settingsNote()
            if let first = report.rejected.first {
                // The cloud refused some notes (most often: the copy has reached the free storage limit). They are not in the copy, so AI tools cannot read them there.
                Text("\(Plural.count(report.rejected.count, "note")) \(Plural.form(report.rejected.count, one: "was", other: "were")) not copied: \(first.reason).")
                    .settingsNote(.warning)
            }
        }
        if let confirmation = model.confirmation {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(confirmation.count) of \(confirmation.total) notes would be removed from the copy.").foregroundStyle(.orange)
                Text("They are gone from this Mac’s workspace as it is shown now. If that is right, remove them from the copy.").settingsNote()
                if !confirmation.folders.isEmpty { Text("In \(CloudFolderCount.list(confirmation.folders, limit: 5)).").settingsNote() }
                Button("Remove Them from the Copy") { model.syncNow(confirmingRemovals: true) }
            }
        }
        if let problem = model.problem { Text(problem).settingsNote(.problem) }
        Button("Sync Now") { model.syncNow() }.disabled(model.isSyncing)
        Text("Changes made while this Mac is offline reach the copy when it is back online.").settingsNote()
    }

    @ViewBuilder private var scope: some View {
        Picker("Copy", selection: Binding(get: { model.settings.cloudAll }, set: { model.setCopiesAll($0) })) {
            Text("All folders").tag(true)
            Text("Chosen folders").tag(false)
        }
        .pickerStyle(.segmented)
        if !model.settings.cloudAll {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Folders")
                    Spacer()
                    Menu("Add Folder") {
                        ForEach(store.folderChoices(including: "").filter { !$0.isEmpty && !model.settings.cloudFolders.contains($0) }, id: \.self) { folder in
                            Button(folder) { model.setFolders(model.settings.cloudFolders + [folder]) }
                        }
                    }
                    .fixedSize().disabled(!model.hasWorkspace)
                }
                ForEach(model.settings.cloudFolders, id: \.self) { folder in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(folder)
                        Spacer()
                        Button { model.setFolders(model.settings.cloudFolders.filter { $0 != folder }) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove")
                    }
                }
                if model.settings.cloudFolders.isEmpty { Text("None: nothing is copied.").foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: What AI tools added

    private var inboxWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AI tools can’t add notes while the copy leaves out the inbox.").foregroundStyle(.orange)
            Text("A note they add must be one the copy can hold, so that they can read it straight away. Include the inbox (“\(MCPPolicy(model.settings).inbox)”) in the copy to let them.")
                .settingsNote()
            Button("Include the Inbox") { model.includeInbox() }
        }
    }

    private func counts(_ status: String) -> Int { model.contributions.counts[status] ?? 0 }

    @ViewBuilder private var contributionsSection: some View {
        let waiting = counts("pending") + counts("retry")
        LabeledContent("Added by AI tools") {
            Text(waiting > 0 ? "\(waiting) waiting for this Mac" : (model.lastApplied.map { "Last added \($0.formatted(.relative(presentation: .named)))" } ?? "Nothing waiting"))
                .foregroundStyle(.secondary)
        }
        if let problem = model.contributionProblem { Text(problem).settingsNote(.problem) }
        ForEach(model.contributions.items) { item in contributionRow(item) }
        Text("What AI tools add while this Mac is off is written to your workspace when NoahOS next runs here. Nothing is lost: what can’t be added stays listed with the reason.")
            .settingsNote()
    }

    private func contributionRow(_ item: CloudContributionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: item.status == "failed" ? "exclamationmark.triangle" : item.status == "skipped_edited" ? "hand.raised" : "clock").foregroundStyle(item.status == "failed" ? .orange : .secondary)
                Text(item.title ?? (item.path as NSString).lastPathComponent).lineLimit(1)
                Text("from \(item.source)").foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(Self.statusText(item)).foregroundStyle(.secondary)
            }
            if let why = item.lastError, !why.isEmpty { Text(why).settingsNote() }
            if item.canRetry || item.canPutInInbox || item.status != "pending" {
                HStack {
                    if item.canRetry { Button("Retry") { model.resolve(item, .retry) } }
                    if item.canPutInInbox { Button("Put in Inbox") { model.resolve(item, .inbox) } }
                    Button("Dismiss", role: .destructive) { model.resolve(item, .dismiss) }
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private static func statusText(_ item: CloudContributionItem) -> String {
        let what = item.kind == "append" ? "addition" : item.kind == "replace" ? "update" : "note"
        switch item.status {
        case "pending": return "Waiting for this Mac"
        case "retry": return "Will try again (\(item.attempts) of 5)"
        case "failed": return "Could not be added"
        case "skipped_edited": return "Left alone: the \(what) is out of date"
        default: return item.status
        }
    }
}

/// The cloud's address and this Mac's device token (shared with the phone through iCloud Keychain): what the copy and Career Discovery both need, so both Settings sections show it.
struct CloudConnectionFields: View {
    @Environment(CloudModel.self) private var model
    @State private var token = ""
    /// The address as it is typed: saved (to the pairing the phone shares) on Return, when the field is left, or when Settings closes, not at each keystroke.
    @State private var server: String?
    @FocusState private var editingServer: Bool

    var body: some View {
        LabeledContent("Server address") {
            TextField("https://… (your Vercel address)", text: Binding(get: { server ?? model.serverAddress }, set: { server = $0 }))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                .focused($editingServer)
                .onSubmit(saveServer)
                .onChange(of: editingServer) { if !editingServer { saveServer() } }
                .onDisappear(perform: saveServer)
        }
        LabeledContent("Device token") {
            HStack {
                SecureField(model.hasToken ? "Saved in the Keychain" : "from the setup", text: $token)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .onSubmit { model.saveToken(token); token = "" }
                if !token.isEmpty { Button("Save") { model.saveToken(token); token = "" } }
                else if model.hasToken { Button("Forget", role: .destructive) { model.forgetToken() } }
            }
        }
        if let problem = model.problem, !model.isEnabled { Text(problem).settingsNote(.problem) }
    }

    private func saveServer() {
        if let server { model.serverAddress = server.trimmingCharacters(in: .whitespacesAndNewlines) }
        server = nil
    }
}
