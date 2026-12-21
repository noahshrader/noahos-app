import SwiftUI

/// Timeline: what the dots down its right edge are made of, when the person was born and how old they mean to get (`TimelineSettings`). The Timeline
/// itself is opened from the planner folder's list, on the phone as well, which has the same settings: they are kept in the vault.
struct TimelineSettingsSection: View {
    @Environment(VaultStore.self) private var store

    private var settings: TimelineSettings { store.state.timeline }

    private var birthday: Binding<Date> {
        Binding(get: { settings.birthDay?.date() ?? Date() },
                set: { date in store.updateState { $0.timeline.birthday = CalendarDay(date).key } })
    }

    private var endingAge: Binding<Int> {
        Binding(get: { settings.endingAge }, set: { age in store.updateState { $0.timeline.endingAge = age } })
    }

    var body: some View {
        Section {
            Text("The Timeline, opened from the planner folder, goes through the pictures in the daily notes. The dots at its edge show how far through your life the day you are looking at is, in stretches of about five years.")
                .font(.callout).foregroundStyle(.secondary)
            DatePicker("Birthday", selection: birthday, in: ...Date(), displayedComponents: .date)
                .disabled(store.vaultURL == nil)
            Stepper(value: endingAge, in: 1...120) { LabeledContent("Ending age", value: settings.endingAge.formatted()) }
                .disabled(store.vaultURL == nil)
            if store.vaultURL == nil { Text("Open a vault to change these settings.").font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Timeline")
        }
    }
}
