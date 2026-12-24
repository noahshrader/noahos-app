import SwiftUI

/// The settings both apps have, one `Form` section for each (the Mac's Settings window, the phone's Settings sheet): what applies to the whole vault, and is kept in it
/// (`VaultState`), so a change on one device is the other's. Each section changes the vault's state itself; what a platform does besides, or draws its own way, is
/// given to it (`PlannerSettingsSection`).

/// General: what applies to the whole vault.
struct GeneralSettingsSection: View {
    let vault: VaultCore

    private var sort: Binding<NoteSort> { Binding(get: { vault.state.defaultSort }, set: { sort in vault.updateState { $0.defaultSort = sort } }) }

    var body: some View {
        Section {
            Picker("Default sort", selection: sort.field) {
                ForEach(NoteSortField.allCases) { Text($0.label).tag($0) }
            }
            Picker("Default order", selection: sort.direction) {
                ForEach(NoteSortDirection.allCases) { Text($0.label).tag($0) }
            }
        } header: {
            Text("General")
        } footer: {
            Text("How notes are listed in every folder, except those you sorted yourself with Sort By in the list's header. Sorting All Notes or a tag changes this too.")
        }
        .disabled(vault.vaultURL == nil)
    }
}

/// Inbox: turn it on, and choose the folder it is kept in. While it is on, the inbox is shown at the top of the sidebar (a tab of its own on the phone), nothing
/// is added to its folder, and the folder is not renamed, moved or deleted (`InboxSettings`).
struct InboxSettingsSection: View {
    let vault: VaultCore

    private var isEnabled: Binding<Bool> { Binding(get: { vault.state.inbox.enabled }, set: { on in vault.updateState { $0.inbox.enabled = on } }) }
    private var folder: Binding<String> { Binding(get: { vault.state.inbox.folder }, set: { folder in vault.updateState { $0.inbox.folder = folder } }) }

    var body: some View {
        Section {
            Toggle("Enable inbox", isOn: isEnabled)
            Picker("Inbox folder", selection: folder) {
                ForEach(vault.folderChoices(including: vault.state.inbox.folder), id: \.self) { Text($0.isEmpty ? "Vault root" : $0).tag($0) }
            }
            .disabled(!vault.state.inbox.enabled)
        } header: {
            Text("Inbox")
        } footer: {
            Text("What arrives to be sorted later is put in the inbox's folder, shown at the top of the sidebar (a tab on the phone). While the inbox is enabled nothing can be added to it from the app, and its folder cannot be renamed, moved or deleted; the notes in it are sorted out like any notes. The folder need not exist yet.")
        }
        .disabled(vault.vaultURL == nil)
    }
}

/// The planner: keep it, and choose the day template each day's note is made from and the planner folder, where the years are kept. The Mac makes the notes
/// (`DailiesModel`), so it is told when the planner is turned on (`didEnable`); the way a note is chosen is each platform's (`template`: the row, given the template
/// now chosen and what chooses another).
struct PlannerSettingsSection<Template: View>: View {
    let vault: VaultCore
    var didEnable: () -> Void = {}
    @ViewBuilder let template: (_ selection: String?, _ choose: @escaping (String?) -> Void) -> Template

    private var isEnabled: Binding<Bool> {
        Binding(get: { vault.state.dailyNote.enabled }, set: { on in
            vault.updateState { $0.dailyNote.enabled = on }
            if on { didEnable() }
        })
    }
    private var folder: Binding<String> { Binding(get: { vault.state.goals.plannerFolder }, set: { folder in vault.updateState { $0.goals.plannerFolder = folder } }) }

    var body: some View {
        Section {
            Toggle("Enable Planner", isOn: isEnabled)
            template(vault.state.dailyNote.template) { path in vault.updateState { $0.dailyNote.template = path } }
            Picker("Planner folder", selection: folder) {
                ForEach(vault.folderChoices(including: vault.state.goals.plannerFolder), id: \.self) { Text($0).tag($0) }
            }
        } header: {
            Text("Planner")
        } footer: {
            Text("The planner folder, with the years in it, is shown at the top of the sidebar with a notebook icon (the Planner tab on the phone). Every day gets a note in the year's folder, made from the day template and pinned at the top, by NoahOS on the Mac when it is open; the day before's is unpinned; each new year's folder is made in it. The planner always has a note called Development Plan in its folder, made if there is not one.")
        }
        .disabled(vault.vaultURL == nil)
    }
}

/// Timeline: what the dots down its right edge are made of, when the person was born and how old they mean to get (`TimelineSettings`). The Timeline
/// itself is opened from the planner folder's list, on the phone as well.
struct TimelineSettingsSection: View {
    let vault: VaultCore

    private var settings: TimelineSettings { vault.state.timeline }

    private var birthday: Binding<Date> {
        Binding(get: { settings.birthDay?.date() ?? Date() },
                set: { date in vault.updateState { $0.timeline.birthday = CalendarDay(date).key } })
    }

    private var endingAge: Binding<Int> {
        Binding(get: { settings.endingAge }, set: { age in vault.updateState { $0.timeline.endingAge = age } })
    }

    var body: some View {
        Section {
            DatePicker("Birthday", selection: birthday, in: ...Date(), displayedComponents: .date)
            Stepper(value: endingAge, in: 1...120) { LabeledContent("Ending age", value: settings.endingAge.formatted()) }
        } header: {
            Text("Timeline")
        } footer: {
            Text("The Timeline, opened from the planner folder, goes through the pictures in the daily notes. The dots at its edge show how far through your life the day you are looking at is, in stretches of about five years.")
        }
        .disabled(vault.vaultURL == nil)
    }
}

/// A note in a list of notes to choose from: its title, and under it the folder it is in.
struct NotePickerRow: View {
    let note: NoteRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(note.title)
            if !note.folder.isEmpty { Text(note.folder).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

extension VaultIndex {
    /// What to call the note a setting names by its path: its title, or the name in the path where it is not a note of the vault (it was moved or deleted), which
    /// a setting shows as a problem.
    func chosenTitle(_ path: String) -> (title: String, isMissing: Bool) {
        guard let note = notesByID[path] else { return (NotePath.title(of: path), true) }
        return (note.title, false)
    }
}
