import SwiftUI

/// Career Discovery (Settings): the switch, the profile it searches by, and the sources it reads. It is off until turned on, and needs the cloud's address and device token: the cloud does the
/// searching, with this Mac off. The profile is the workspace's, so the phone has it too; while the feature is off the cloud is told only that, and holds no profile.
struct CareerSettingsSection: View {
    @Environment(CareerModel.self) private var model
    @Environment(WorkspaceStore.self) private var store
    @State private var newAddress = ""
    @State private var addressProblem = false
    /// The source the person has asked to remove, until they confirm: one click never takes a source away.
    @State private var removing: CareerSource?
    @State private var confirmingDelete = false

    private var settings: CareerSettings { model.settings }

    var body: some View {
        Section {
            Toggle("Enable Career Discovery", isOn: Binding(get: { settings.enabled }, set: { model.setEnabled($0) }))
                .disabled(!model.canTurnOn && !settings.enabled)
            if !model.canTurnOn && !settings.enabled {
                if store.workspaceURL == nil {
                    Text("Open a workspace first.").settingsNote()
                } else {
                    CloudConnectionFields()
                }
            }
            if settings.enabled { status }
            DisclosureGroup("Profile") { profile }
            DisclosureGroup("Sources") { sources }
        } header: {
            Text("Career Discovery")
        }
        .onAppear { model.refresh() }
        .disabled(store.workspaceURL == nil)
        .confirmationDialog(removing.map { "Remove \($0.name)?" } ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { source in
            Button("Remove", role: .destructive) { model.update { $0.sources.removeAll { $0.id == source.id } } }
        }
        .confirmationDialog("Delete every role Career Discovery found?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete roles", role: .destructive) { model.deleteRoles() }
        }
    }

    // MARK: Status

    @ViewBuilder private var status: some View {
        LabeledContent("Status") {
            HStack {
                Text(statusLine).foregroundStyle(.secondary)
                Button("Run now") { model.runNow() }.disabled(model.isWorking)
                Button("Delete roles", role: .destructive) { confirmingDelete = true }.disabled(model.isWorking)
            }
        }
        if let reading = model.status?.model {
            LabeledContent("Model") { Text(reading.line).foregroundStyle(.secondary) }
        }
        if let problem = model.problem { Text(problem).settingsNote(.problem) }
    }

    private var statusLine: String {
        if model.isRunning { return "Looking for roles…" }
        if model.isWorking { return "Telling the cloud…" }
        guard let status = model.status else { return "Waiting" }
        guard let last = status.lastRunAt.flatMap(CareerDate.parse) else { return "Has not looked for roles yet" }
        let when = "Last ran \(last.formatted(.relative(presentation: .named)))"
        return status.roles.map { "\(when), \(Plural.count($0, "role"))" } ?? when
    }

    // MARK: The profile

    @ViewBuilder private var profile: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What I’m looking for")
            TextField("What I’m looking for", text: Binding(get: { settings.lookingFor }, set: { text in model.update { $0.lookingFor = text } }), axis: .vertical)
                .lineLimit(4...10)
                .labelsHidden()
        }
        ListField(title: "Titles to include", items: settings.includeTitles) { items in model.update { $0.includeTitles = items } }
        ListField(title: "Titles to leave out", items: settings.excludeTitles) { items in model.update { $0.excludeTitles = items } }
        ListField(title: "Keywords", items: settings.keywords) { items in model.update { $0.keywords = items } }
        ListField(title: "Companies to leave out", items: settings.blockedCompanies) { items in model.update { $0.blockedCompanies = items } }
        Picker("Where", selection: Binding(get: { settings.region }, set: { region in model.update { $0.region = region } })) {
            ForEach(CareerRegion.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        TextField("Lowest yearly pay", value: Binding(get: { settings.salaryFloor }, set: { floor in model.update { $0.salaryFloor = floor.flatMap { $0 > 0 ? $0 : nil } } }), format: .number.grouping(.never), prompt: Text("None"))
        Stepper(value: Binding(get: { settings.evaluationLimit }, set: { limit in model.update { $0.evaluationLimit = limit } }), in: CareerSettings.evaluationLimits) {
            LabeledContent("Roles read by the model a day", value: settings.evaluationLimit.formatted())
        }
    }

    // MARK: The sources

    @ViewBuilder private var sources: some View {
        ForEach(settings.sources) { source in
            HStack {
                Text(source.name)
                if let failed = model.status?.sources.first(where: { $0.address == source.address && $0.ok == false }) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary).help(failed.error ?? "The last check failed.").accessibilityLabel("The last check failed")
                }
                Spacer()
                if source.kind.label != source.name { Text(source.kind.label).foregroundStyle(.secondary) }      // a site's name is its kind: said once
                Button("Remove \(source.name)", systemImage: "minus.circle") { removing = source }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        HStack {
            TextField("Add a source", text: $newAddress, prompt: Text("Paste an address"))
                .onSubmit(add)
                .onChange(of: newAddress) { addressProblem = false }
            Button("Add", action: add).disabled(newAddress.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        if addressProblem { Text("That is not an address I can read, or it is already here.").settingsNote(.warning) }
    }

    private func add() {
        guard !newAddress.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var updated = settings
        if updated.addSource(address: newAddress) {
            model.update { $0.sources = updated.sources }
            newAddress = ""
            addressProblem = false
        } else {
            addressProblem = true
        }
    }
}

/// A list of words or phrases in one field, separated by commas: kept as typed until Return or leaving the field (each keystroke would take a comma the person has just typed).
private struct ListField: View {
    let title: String
    let items: [String]
    let commit: ([String]) -> Void
    @State private var text: String
    @FocusState private var isEditing: Bool

    init(title: String, items: [String], commit: @escaping ([String]) -> Void) {
        self.title = title
        self.items = items
        self.commit = commit
        _text = State(initialValue: items.joined(separator: ", "))
    }

    var body: some View {
        TextField(title, text: $text, axis: .vertical)
            .focused($isEditing)
            .onSubmit(save)
            .onChange(of: isEditing) { if !isEditing { save() } }
            .onChange(of: items) { if !isEditing { text = items.joined(separator: ", ") } }
    }

    private func save() {
        let parsed = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if parsed != items { commit(parsed) }
        text = parsed.joined(separator: ", ")
    }
}
