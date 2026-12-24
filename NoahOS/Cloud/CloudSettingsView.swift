import SwiftUI

/// The cloud copy (Settings): turn it on (after seeing what it would copy), choose all folders or some, and see when it was last brought up to date. The vault is
/// the original; the copy is what AI tools read when this Mac is off.
struct CloudSettingsSection: View {
    @Environment(CloudModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var token = ""
    @State private var confirmingOn = false
    @State private var preview = CloudScope.Preview()
    @State private var turningOff = false

    var body: some View {
        Section {
            Toggle("Keep a copy of my notes in the cloud", isOn: Binding(get: { model.isEnabled }, set: { on in
                if on { preview = model.preview(); confirmingOn = true } else { turningOff = true }
            }))
            .disabled(!model.hasVault || !model.isConfigured)
            if !model.isConfigured { connection }
            else if model.isEnabled { status }
            scope
            DisclosureGroup("Connection") { connection }
            if !model.isEnabled, model.isConfigured {
                Text("AI tools can read this copy when your Mac is off. Your vault stays the original, and nothing is copied until you turn this on.")
                    .font(.callout).foregroundStyle(.secondary)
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
        .confirmationDialog("Turn off the cloud copy?", isPresented: $turningOff, titleVisibility: .visible) {
            Button("Turn Off and Delete the Copy", role: .destructive) { model.turnOff(deletingCopy: true) }
            Button("Turn Off, Keep the Copy") { model.turnOff(deletingCopy: false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your notes on this Mac and in iCloud are not changed either way. A copy that is kept goes on being read by AI tools, but is not updated.")
        }
    }

    // MARK: Pieces

    private var confirmTitle: String { "Copy \(preview.notes) notes to the cloud?" }

    private var confirmMessage: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(preview.bytes), countStyle: .file)
        let names = preview.folders.map { ($0.name.isEmpty ? "Notes at the top" : $0.name) + " (\($0.notes))" }.joined(separator: ", ")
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
                .font(.callout).foregroundStyle(.secondary)
        }
        if let confirmation = model.confirmation {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(confirmation.count) of \(confirmation.total) notes would be removed from the copy.").foregroundStyle(.orange)
                Text("They are gone from this Mac's vault as it is shown now. If that is right, remove them from the copy.").font(.callout).foregroundStyle(.secondary)
                Button("Remove Them from the Copy") { model.syncNow(confirmingRemovals: true) }
            }
        }
        if let problem = model.problem { Text(problem).font(.callout).foregroundStyle(.red) }
        Button("Sync Now") { model.syncNow() }.disabled(model.isSyncing)
        Text("Changes made while this Mac is offline reach the copy when it is back online.").font(.callout).foregroundStyle(.secondary)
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
                    .fixedSize().disabled(!model.hasVault)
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

    @ViewBuilder private var connection: some View {
        LabeledContent("Server address") {
            TextField("https://… (your Vercel address)", text: Binding(get: { model.serverAddress }, set: { model.serverAddress = $0 }))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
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
        if let problem = model.problem, !model.isEnabled { Text(problem).font(.callout).foregroundStyle(.red) }
    }
}
