import SwiftUI

/// AI connections (MCP): turn the server on, give it its public address, choose what AI tools may use (everything, or chosen folders), and set
/// up the sign-in. What the tools did is in a log file (`MCPLog`), not here.
struct MCPSettingsSection: View {
    @Environment(MCPModel.self) private var model
    @Environment(VaultStore.self) private var store
    @State private var publicURL = ""
    @State private var signInOpen = false

    var body: some View {
        Section {
            Toggle("Allow AI tools to connect", isOn: Binding(get: { model.isEnabled }, set: { model.setEnabled($0) }))
                .disabled(!model.hasVault)
            if model.isEnabled {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        if model.isRunning { Circle().fill(.green).frame(width: 8, height: 8) }
                        Text(model.isRunning ? "Running" : "Starting…").foregroundStyle(.secondary)
                    }
                }
            }
            if let problem = model.problem { Text(problem).font(.callout).foregroundStyle(.red) }
            LabeledContent("Public address") {
                TextField("https://… (your tunnel)", text: $publicURL)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .onSubmit { model.setPublicURL(publicURL) }
                    .onChange(of: publicURL) { _, new in model.setPublicURL(new) }
            }
            if let endpoint = model.publicEndpoint {
                LabeledContent("Give tools") { copyable(endpoint) }
            }
            access
            DisclosureGroup("Sign-in", isExpanded: $signInOpen) { provider }
        } header: {
            Text("AI connections")
        }
        .onAppear {
            publicURL = model.publicURL
            // Open when it needs the person: no provider yet, or a sign-in waiting to be allowed.
            signInOpen = !model.oauth.isConfigured || !model.refusedSubjects.isEmpty
        }
        .onChange(of: model.refusedSubjects) { _, refused in if !refused.isEmpty { signInOpen = true } }
    }

    // MARK: Helpers

    private func copyable(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(text).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            copyButton(text)
        }
    }

    private func copyButton(_ text: String) -> some View {
        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.borderless).help("Copy")
    }

    // MARK: Provider

    @ViewBuilder private var provider: some View {
        Text("AI tools sign in through a provider such as WorkOS. Only the sign-ins you allow below can use your notes.")
            .font(.callout).foregroundStyle(.secondary)
        LabeledContent("Provider address") {
            TextField("https://….authkit.app", text: Binding(get: { model.oauth.issuer }, set: { value in model.changeOAuth { $0.issuer = value } }))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
        }
        LabeledContent("Client ID") {
            TextField("from the provider", text: Binding(get: { model.oauth.audience }, set: { value in model.changeOAuth { $0.audience = value } }))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
        }
        if model.oauth.isConfigured && model.publicEndpoint == nil {
            Text("Set the public address above too.").font(.callout).foregroundStyle(.orange)
        }
        ForEach(model.oauth.allowedSubjects, id: \.self) { subject in
            LabeledContent {
                Button("Remove", role: .destructive) { model.changeOAuth { $0.allowedSubjects.removeAll { $0 == subject } } }
            } label: {
                VStack(alignment: .leading, spacing: 2) { Text("Allowed"); Text(subject).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
        ForEach(model.refusedSubjects, id: \.self) { subject in
            LabeledContent {
                Button("Allow") { model.allow(subject: subject) }
            } label: {
                VStack(alignment: .leading, spacing: 2) { Text("Signed in, not yet allowed").foregroundStyle(.orange); Text(subject).font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
    }

    // MARK: Access

    /// Everything, or chosen folders, for reading and adding alike: one choice, kept with its list so that going back loses nothing.
    @ViewBuilder private var access: some View {
        if !model.hasVault { Text("Open a vault to choose folders.").font(.callout).foregroundStyle(.secondary) }
        Picker("AI tools can use", selection: Binding(get: { model.settings.readAll }, set: { all in model.change { $0.readAll = all; $0.writeAll = all } })) {
            Text("Everything").tag(true)
            Text("Chosen folders").tag(false)
        }
        .pickerStyle(.segmented)
        if !model.settings.readAll {
            folderList("Folders", footer: "",
                       get: { model.settings.readFolders }, set: { list in model.change { $0.readFolders = list; $0.writeFolders = list } })
        }
        Text("They can read, and add to notes and make new ones when you ask. They can never change or delete what you wrote. New notes go to \(model.settings.inboxFolder).")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func folderList(_ title: String, footer: String, get: @escaping () -> [String], set: @escaping ([String]) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Menu("Add Folder") {
                    ForEach(store.folderChoices(including: "").filter { !$0.isEmpty && !get().contains($0) }, id: \.self) { folder in
                        Button(folder) { set(get() + [folder]) }
                    }
                }
                .fixedSize().disabled(!model.hasVault)
            }
            ForEach(get(), id: \.self) { folder in
                HStack {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(folder)
                    Spacer()
                    Button { set(get().filter { $0 != folder }) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove")
                }
            }
            if get().isEmpty { Text("None").foregroundStyle(.secondary) }
            if !footer.isEmpty { Text(footer).font(.callout).foregroundStyle(.secondary) }
        }
    }
}
