import SwiftUI
import UniformTypeIdentifiers

/// The settings the Mac's Settings window has that a phone has a use for: the vault's own (`VaultSettingsSections`, kept in the vault, so a change here is the Mac's and the
/// other way round), and the vault's folder. Granola and the AI connections are the Mac's. A sheet like the others, over the screen it was opened from: the title is the form's
/// first heading (`SheetTitle`), and the sheet is closed with its close button or a swipe down.
struct SettingsScreen: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.dismiss) private var dismiss
    /// The system's folder picker is up: from this screen's button, so that it is over this sheet and not under it.
    @State private var isChoosingFolder = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Folder", value: vault.vaultURL?.lastPathComponent ?? "None")
                    Button("Choose Another Folder…") { isChoosingFolder = true }
                } header: {
                    SheetTitle("Settings", inForm: true)
                } footer: {
                    Text("The folder in iCloud Drive that holds your notes. The Mac opens the same one.")
                }
                GeneralSettingsSection(vault: vault)
                InboxSettingsSection(vault: vault)
                PlannerSettingsSection(vault: vault) { selection, choose in
                    NavigationLink {
                        DayTemplatePicker(selection: selection, choose: choose)
                    } label: {
                        LabeledContent("Day Template") {
                            let chosen = selection.map(vault.index.chosenTitle)
                            Text(chosen?.title ?? "None").foregroundStyle(chosen?.isMissing == true ? Color.red : Color.secondary)
                        }
                    }
                }
                TimelineSettingsSection(vault: vault)
            }
            .sheetForm()
            .sheetTitleBar("Settings")
            .sheetCloseButton()
            .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
                vault.choose(result)
                dismiss()
            }
        }
        .threeQuarterSheet(canGoFull: true)
    }
}

/// The note a day's note is made from, chosen from a search of the vault's notes: a tap chooses it and goes back, and No Template takes the choice away.
private struct DayTemplatePicker: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.dismiss) private var dismiss
    let selection: String?
    let choose: (String?) -> Void
    @State private var query = ""

    var body: some View {
        List {
            if selection != nil {
                Button("No Template", role: .destructive) { pick(nil) }
            }
            ForEach(vault.index.notes(withPathContaining: query)) { note in
                Button { pick(note.id) } label: {
                    HStack {
                        NotePickerRow(note: note)
                        Spacer()
                        if note.id == selection { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                }
                .tint(.primary)
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Search notes")
        .navigationTitle("Day Template")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ path: String?) {
        choose(path)
        dismiss()
    }
}
