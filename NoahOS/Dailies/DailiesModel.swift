import SwiftUI
import Observation

/// Dailies: with it on, every day has its note in the year's folder, made from the template and pinned at the top, and the note of the
/// day before is unpinned; when a year ends, its folder goes into the planner folder and the new year's takes its place in the sidebar.
///
/// It runs (`roll`) when a vault is opened, when it is turned on, when the day changes (macOS says so at midnight, and when the Mac wakes
/// after it) and when the app is brought forward; each time it only does what is not done yet, so running it again changes nothing.
/// The settings are the vault's (`VaultState.dailyNote`, and the planner folder `VaultState.goals`, where the plans of the years are).
@MainActor @Observable final class DailiesModel {
    let store: VaultStore
    @ObservationIgnored private var isRolling = false
    /// A roll was asked for while one was running: it may have started before what it was asked for (a new day, a changed setting).
    @ObservationIgnored private var rollIsDue = false

    init(store: VaultStore) {
        self.store = store
        let center = NotificationCenter.default
        for name in [Notification.Name.NSCalendarDayChanged, NSApplication.didBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rollSoon() }
            }
        }
    }

    // MARK: Settings

    var settings: DailyNoteSettings { store.state.dailyNote }
    var hasVault: Bool { store.vaultURL != nil }
    var plannerFolder: String { store.state.goals.plannerFolder }
    var plannerChoices: [String] { store.folderChoices(including: plannerFolder) }

    func setEnabled(_ enabled: Bool) {
        store.updateState { $0.dailyNote.enabled = enabled }
        if enabled { rollSoon() }
    }

    func setTemplate(_ path: String?) { store.updateState { $0.dailyNote.template = path } }

    func setPlannerFolder(_ folder: String) { store.updateState { $0.goals.plannerFolder = folder } }

    // MARK: Rolling over to today

    func rollSoon() { Task { await roll() } }

    /// Makes `date`'s note and pins it, unpins the last one, and moves the folders of past years into the planner folder, the new year's
    /// folder taking the place of the last year's, for `day` (now unless a scenario says otherwise). Does nothing while off; one asked for while another is running follows it.
    func roll(on day: Date? = nil) async {
        guard settings.enabled, hasVault else { return }
        guard !isRolling else { rollIsDue = true; return }
        isRolling = true
        defer { isRolling = false }
        repeat {
            rollIsDue = false
            await rollOnce(on: day ?? Date())   // the time as of each time round: a roll that was due may be for the next day
        } while rollIsDue
    }

    private func rollOnce(on date: Date) async {
        await store.refreshIndex()
        let settings = settings
        let yearFolder = FolderPath.parent(of: DailyNote.path(for: date, settings: settings))
        let level = FolderPath.parent(of: yearFolder)
        let folders = store.index.folders.paths
        let past = DailyNote.pastYearFolders(among: folders, settings: settings, on: date)
        let isNewYear = !past.isEmpty && !folders.contains(yearFolder)
        let shown = store.folderTree.folders(in: level).map(\.name)
        let place = past.compactMap { shown.firstIndex(of: FolderPath.name(of: $0)) }.min()   // where the last year is in the sidebar
        for folder in past { _ = await store.movingFolder(folder, into: plannerFolder) }
        guard let note = await store.ensureDailyNote(for: date) else { return }
        if let place, isNewYear {
            let names = store.folderTree.folders(in: level).map(\.name)
            store.updateState { $0.placeFolder(FolderPath.name(of: yearFolder), in: level, among: names, at: place) }
        }
        store.updateState { $0.pinDay(DailyNote.name(for: date), note: note.path) }
    }
}
