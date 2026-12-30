import SwiftUI
import Observation

/// The planner, kept: every day has its note in the year's folder in the planner folder (`Planner/2026`), made from the template and pinned at the
/// top, and the note of the day before is unpinned. The sidebar shows the planner folder above the folders (`WorkspaceState.plannerFolder`), with the years in it;
/// when the year ends the new year's folder is made in it. (Where the years were once kept, at the top of the workspace, a year's folder is gathered into
/// the planner folder.)
///
/// It runs (`roll`) when a workspace is opened, when it is turned on, when the day changes (macOS says so at midnight, and when the Mac wakes
/// after it) and when the app is brought forward; each time it only does what is not done yet, so running it again changes nothing.
/// The settings are the workspace's (`WorkspaceState.dailyNote`, and the planner folder `WorkspaceState.goals`, where the plans of the years are).
@MainActor @Observable final class DailiesModel {
    let store: WorkspaceStore
    @ObservationIgnored private var isRolling = false
    /// A roll was asked for while one was running: it may have started before what it was asked for (a new day, a changed setting).
    @ObservationIgnored private var rollIsDue = false
    /// What the last complete roll was for. A roll for the same workspace, day and planner folder, with today's note in the index, does not scan the workspace first: the
    /// watcher keeps the index up to date, and bringing the app forward would otherwise start a full scan each time.
    @ObservationIgnored private var rolled: Rolled?
    private struct Rolled: Equatable { let workspace: URL?, day: String, planner: String }
    /// The notes a merge has left behind and the person has been told of: told once, not at every roll.
    @ObservationIgnored private var toldOfLeft: Set<String> = []

    init(store: WorkspaceStore) {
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
    var hasWorkspace: Bool { store.workspaceURL != nil }
    var plannerFolder: String { store.state.goals.plannerFolder }

    // MARK: Rolling over to today

    func rollSoon() { Task { await roll() } }

    /// Gathers the year folders at the top of the workspace into the planner folder, makes `day`'s note and pins it, and unpins the last one (`day`
    /// is now unless a scenario says otherwise). Does nothing while off; one asked for while another is running follows it.
    func roll(on day: Date? = nil) async {
        guard settings.enabled, hasWorkspace else { return }
        guard !isRolling else { rollIsDue = true; return }
        isRolling = true
        defer { isRolling = false }
        repeat {
            rollIsDue = false
            await rollOnce(on: day ?? Date())   // the time as of each time round: a roll that was due may be for the next day
        } while rollIsDue
    }

    private func rollOnce(on date: Date) async {
        let now = Rolled(workspace: store.workspaceURL, day: DailyNote.name(for: date), planner: plannerFolder)
        if rolled != now || store.index.notesByID[store.state.dailyNotePath(on: date)] == nil { await store.refreshIndex() }
        await gatherStrayYears()
        guard let note = await store.ensureDailyNote(for: date) else { rolled = nil; return }
        rolled = now
        store.updateState { $0.pinDay(DailyNote.name(for: date), note: note.path) }
        await store.ensurePlannerNotes()
    }

    /// A year folder at the top of the workspace goes into the planner folder: moved as it is, or, where the planner folder has that year, its notes
    /// moved in (`WorkspaceStore.mergingFolder`; the person is told once of the notes left). Not while the planner folder is not there to go into: the daily note makes it, and the next roll does this.
    private func gatherStrayYears() async {
        let folders = store.index.folders.paths
        guard folders.contains(plannerFolder) else { return }
        for stray in DailyNote.strayYearFolders(among: folders, planner: plannerFolder) {
            let year = FolderPath.join(plannerFolder, FolderPath.name(of: stray))
            if folders.contains(year) {
                let left = await store.mergingFolder(stray, into: year, blank: await store.dailyNoteTemplate())
                let new = left.filter { toldOfLeft.insert($0).inserted }
                if !new.isEmpty {
                    store.addNotice("These notes were left in “\(FolderPath.name(of: stray))”, because “\(FolderPath.name(of: year))” has a different note of the same name, or they are not downloaded from iCloud yet: "
                                    + new.map { "“\(FolderPath.name(of: $0))”" }.joined(separator: ", ") + ".")
                }
            } else { _ = await store.movingFolder(stray, into: plannerFolder) }
        }
    }
}
