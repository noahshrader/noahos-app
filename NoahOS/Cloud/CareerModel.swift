import Foundation
import Observation

/// Career Discovery's switch, from this Mac: keeps the cloud told of the settings (`CareerSync`) and what it says back. The settings themselves are the workspace's (`WorkspaceState.career`, so
/// the phone has them too, and its Settings page changes them; the phone tells the cloud its own changes, `CareerFeed.tell`). Nothing is sent while the feature is off and the cloud has never been told it was on; turning it off tells the cloud once, and the
/// cloud then holds no profile.
@MainActor @Observable final class CareerModel {
    private let store: WorkspaceStore
    private let cloud: CloudModel
    /// What the page reads and does (the roles, the counts, Save and Dismiss), which the phone has as well (`CareerFeed`); this model tells the cloud the settings and keeps its status there.
    let feed: CareerFeed
    /// What the cloud said the last time it was told.
    var status: CareerStatus? { feed.status }
    private(set) var problem: String?
    private(set) var isWorking = false
    /// The cloud is looking for roles because it was asked to (`runNow`), not only being told the settings.
    private(set) var isRunning = false
    /// Whether the cloud was told, in this run of the app, that the feature is on, so that turning it off is told too.
    @ObservationIgnored private var cloudHoldsProfile = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false

    private static let notConnected = "Connect to the cloud first: its address and this Mac’s device token."

    init(store: WorkspaceStore, cloud: CloudModel) {
        self.store = store
        self.cloud = cloud
        feed = CareerFeed(isEnabled: { [unowned store] in store.state.career.enabled }, sync: { [unowned cloud] in cloud.careerSync() })
    }

    var settings: CareerSettings { store.state.career }
    /// The switch can be turned on with a workspace open and the cloud's address and device token set (Cloud copy, Connection).
    var canTurnOn: Bool { cloud.hasWorkspace && cloud.isConfigured }

    func update(_ change: @escaping (inout CareerSettings) -> Void) { store.updateState { change(&$0.career) } }

    func setEnabled(_ on: Bool) {
        guard on == false || canTurnOn else { return }
        update { $0.enabled = on }
        pushSoon(after: .zero)
    }

    /// The settings changed (any of them): told to the cloud once the person has stopped editing, while the feature is on.
    func settingsChanged() { pushSoon(after: .seconds(2)) }

    /// A workspace was opened, or Settings was: the cloud is told again if the feature is on, which also brings its status up to date.
    func refresh() { if settings.enabled { pushSoon(after: .zero) } }

    /// The app came to the front: the status is read again, unless something is being told to the cloud, which brings it up to date itself.
    func refreshStatus() { if !isWorking { feed.refreshStatus() } }

    /// Deletes what discovery found (not the profile): the roles and what each source said.
    func deleteRoles() {
        work(running: false) { client, _ in
            try await client.deleteRoles()
            self.feed.clearRoles()
            self.feed.status = try await client.status()
        }
    }

    /// Asks the cloud to look now, with the settings as they are here: they are told first, so what it reads is what is set, and its status is read after.
    func runNow() {
        guard settings.enabled, !isWorking else { return }
        work(running: true) { client, settings in
            self.feed.status = try await client.push(settings)
            self.cloudHoldsProfile = true
            _ = try await client.runNow()
            self.feed.status = try await client.status()
            if self.feed.hasLoaded { self.feed.loadRoles() }      // the page, if it has been open, shows what the run found
        }
    }

    private func pushSoon(after delay: Duration) {
        guard feed.offline == nil, settings.enabled || cloudHoldsProfile else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.push()
        }
    }

    private func push() {
        guard !isWorking else { runAgain = true; return }
        guard settings.enabled || cloudHoldsProfile else { return }
        work(running: false) { client, settings in
            self.feed.status = try await client.push(settings)
            self.cloudHoldsProfile = settings.enabled
        }
    }

    /// One thing at a time is said to the cloud: what is wanted meanwhile waits (`runAgain`) and is told after.
    private func work(running: Bool, _ job: @escaping (CareerSync, CareerSettings) async throws -> Void) {
        guard let client = cloud.careerSync() else {
            problem = Self.notConnected
            return
        }
        isWorking = true
        isRunning = running
        let settings = self.settings
        task = Task {
            defer {
                isWorking = false
                isRunning = false
                if runAgain { runAgain = false; pushSoon(after: .seconds(1)) }
            }
            do {
                try await job(client, settings)
                problem = nil
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
