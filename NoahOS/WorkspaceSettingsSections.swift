import SwiftUI

/// The Mac's Settings window's sections for what applies to the whole workspace, one `Form` section for each: kept in the workspace (`WorkspaceState`), so a change here is the phone's too
/// (which has them in the system's Settings app, `SystemSettings`). Each section changes the workspace's state itself; what the Mac does besides is given to it (`PlannerSettingsSection`).

/// General: what applies to the whole workspace.
struct GeneralSettingsSection: View {
    let workspace: WorkspaceCore

    private var theme: Binding<Theme> { Binding(get: { workspace.state.theme }, set: { theme in workspace.updateState { $0.theme = theme } }) }
    private var sort: Binding<NoteSort> { Binding(get: { workspace.state.defaultSort }, set: { sort in workspace.updateState { $0.defaultSort = sort } }) }
    private var linkChips: Binding<Bool> { Binding(get: { workspace.state.linkChips }, set: { on in workspace.updateState { $0.linkChips = on } }) }

    var body: some View {
        Section {
            Picker("Theme", selection: theme) {
                ForEach(Theme.allCases) { Text($0.label).tag($0) }
            }
            Picker("Default sort", selection: sort.field) {
                ForEach(NoteSortField.allCases) { Text($0.label).tag($0) }
            }
            Picker("Default order", selection: sort.direction) {
                ForEach(NoteSortDirection.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Link chips", isOn: linkChips)
        } header: {
            Text("General")
        } footer: {
            Text("The theme sets the typefaces the app is dressed in, on the Mac and the phone. The sort is how notes are listed in every folder, except those you sorted yourself with Sort By in the list’s header; sorting All Notes or a tag changes this too. Link chips show a note’s links as small rounded chips with their site’s icon, which is asked of the site itself, once, when its link is first in view; a long name is cut short.")
        }
        .disabled(workspace.workspaceURL == nil)
    }
}

/// Inbox: turn it on, and choose the folder it is kept in. While it is on, the inbox is the first of the sidebar's folders (a tab of its own on the phone), nothing
/// is added to its folder, and the folder is not renamed, moved or deleted (`InboxSettings`).
struct InboxSettingsSection: View {
    let workspace: WorkspaceCore

    private var isEnabled: Binding<Bool> { Binding(get: { workspace.state.inbox.enabled }, set: { on in workspace.updateState { $0.inbox.enabled = on } }) }
    private var folder: Binding<String> { Binding(get: { workspace.state.inbox.folder }, set: { folder in workspace.updateState { $0.inbox.folder = folder } }) }

    var body: some View {
        Section {
            Toggle("Enable inbox", isOn: isEnabled)
            Picker("Inbox folder", selection: folder) {
                ForEach(workspace.folderChoices(including: workspace.state.inbox.folder), id: \.self) { Text($0.isEmpty ? "Workspace root" : $0).tag($0) }
            }
            .disabled(!workspace.state.inbox.enabled)
        } header: {
            Text("Inbox")
        } footer: {
            Text("What arrives to be sorted later is put in the inbox’s folder, shown at the top of the sidebar. While the inbox is enabled nothing can be added to it from the app, and its folder cannot be renamed, moved or deleted; the notes in it are sorted out like any notes. The folder need not exist yet.")
        }
        .disabled(workspace.workspaceURL == nil)
    }
}

/// The planner: keep it, and choose the day template each day's note is made from and the planner folder, where the years are kept. The Mac makes the notes
/// (`DailiesModel`), so it is told when the planner is turned on (`didEnable`).
struct PlannerSettingsSection: View {
    let workspace: WorkspaceCore
    var didEnable: () -> Void = {}

    private var isEnabled: Binding<Bool> {
        Binding(get: { workspace.state.dailyNote.enabled }, set: { on in
            workspace.updateState { $0.dailyNote.enabled = on }
            if on { didEnable() }
        })
    }
    private var folder: Binding<String> { Binding(get: { workspace.state.goals.plannerFolder }, set: { folder in workspace.updateState { $0.goals.plannerFolder = folder } }) }

    var body: some View {
        Section {
            Toggle("Enable planner", isOn: isEnabled)
            LabeledContent("Day template") {
                NotePickerButton(selection: workspace.state.dailyNote.template) { path in workspace.updateState { $0.dailyNote.template = path } }
            }
            Picker("Planner folder", selection: folder) {
                ForEach(workspace.folderChoices(including: workspace.state.goals.plannerFolder), id: \.self) { Text($0).tag($0) }
            }
        } header: {
            Text("Planner")
        } footer: {
            Text("The planner folder, with the years in it, is shown at the top of the sidebar with a notebook icon. Every day gets a note in the year’s folder, made from the day template and pinned at the top; the day before’s is unpinned; each new year’s folder is made in it. The planner always has a note called Development Plan in its folder, made if there is not one.")
        }
        .disabled(workspace.workspaceURL == nil)
    }
}

/// Timeline: what the dots under the date on Home are made of, when the person was born and how old they mean to get (`TimelineSettings`).
struct TimelineSettingsSection: View {
    let workspace: WorkspaceCore

    private var settings: TimelineSettings { workspace.state.timeline }

    private var birthday: Binding<Date> {
        Binding(get: { settings.birthDay?.date() ?? Date() },
                set: { date in workspace.updateState { $0.timeline.birthday = CalendarDay(date).key } })
    }

    private var endingAge: Binding<Int> {
        Binding(get: { settings.endingAge }, set: { age in workspace.updateState { $0.timeline.endingAge = age } })
    }

    var body: some View {
        Section {
            DatePicker("Birthday", selection: birthday, in: ...Date(), displayedComponents: .date)
            Stepper(value: endingAge, in: TimelineSettings.endingAges) { LabeledContent("Ending age", value: settings.endingAge.formatted()) }
        } header: {
            Text("Timeline")
        } footer: {
            Text("The dots under the date on Home show how far through your life today is, in stretches of about five years.")
        }
        .disabled(workspace.workspaceURL == nil)
    }
}
