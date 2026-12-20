import SwiftUI
import Observation

/// Dailies, kept: every day has its note in the year's folder in the planner folder (`Planner/2026`), made from the template and pinned at the
/// top, and the note of the day before is unpinned. The sidebar shows the year's folder under Home as a shortcut (its notes, and no folders under
/// it), and it is in the planner folder with the other years too; when the year ends the new year's folder, made in the planner folder, takes its
/// place under Home. (Where the years were once kept, at the top of the vault, a year's folder is gathered into the planner folder.)
///
/// It runs (`roll`) when a vault is opened, when it is turned on, when the day changes (macOS says so at midnight, and when the Mac wakes
/// after it) and when the app is brought forward; each time it only does what is not done yet, so running it again changes nothing.
/// The settings are the vault's (`VaultState.dailyNote`, and the planner folder `VaultState.goals`, where the plans of the years are).
@MainActor @Observable final class DailiesModel {
    let store: VaultStore
    @ObservationIgnored private var isRolling = false
    /// A roll was asked for while one was running: it may have started before what it was asked for (a new day, a changed setting).
    @ObservationIgnored private var rollIsDue = false
    /// The notes a merge has left behind and the person has been told of: told once, not at every roll.
    @ObservationIgnored private var toldOfLeft: Set<String> = []

    init(store: VaultStore) {
        self.store = store
        let center = NotificationCenter.default
        for name in [Notification.Name.NSCalendarDayChanged, PlatformApp.didBecomeActive] {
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

    /// Gathers the year folders at the top of the vault into the planner folder, makes `day`'s note and pins it, and unpins the last one (`day`
    /// is now unless a scenario says otherwise). Does nothing while off; one asked for while another is running follows it.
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
        await gatherStrayYears()
        guard let note = await store.ensureDailyNote(for: date) else { return }
        store.updateState { $0.pinDay(DailyNote.name(for: date), note: note.path) }
    }

    /// A year folder at the top of the vault goes into the planner folder: moved as it is, or, where the planner folder has that year, its notes
    /// moved in (`VaultStore.mergingFolder`; the person is told once of the notes left). Not while the planner folder is not there to go into: the daily note makes it, and the next roll does this.
    private func gatherStrayYears() async {
        let folders = store.index.folders.paths
        guard folders.contains(plannerFolder) else { return }
        for stray in DailyNote.strayYearFolders(among: folders, planner: plannerFolder) {
            let year = FolderPath.join(plannerFolder, FolderPath.name(of: stray))
            if folders.contains(year) {
                let left = await store.mergingFolder(stray, into: year, blank: store.dailyNoteTemplate())
                let new = left.filter { toldOfLeft.insert($0).inserted }
                if !new.isEmpty {
                    store.addNotice("These notes were left in “\(FolderPath.name(of: stray))”, because “\(FolderPath.name(of: year))” has a different note of the same name, or they are not downloaded from iCloud yet: "
                                    + new.map { "“\(FolderPath.name(of: $0))”" }.joined(separator: ", ") + ".")
                }
            } else { _ = await store.movingFolder(stray, into: plannerFolder) }
        }
    }
}
