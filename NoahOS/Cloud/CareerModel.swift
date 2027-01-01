import Foundation
import Observation

/// Career Discovery's switch, from this Mac: keeps the cloud told of the settings (`CareerSync`) and what it says back. The settings themselves are the workspace's (`WorkspaceState.career`, so
/// the phone has them too); only a Mac pushes them. Nothing is sent while the feature is off and the cloud has never been told it was on; turning it off tells the cloud once, and the
/// cloud then holds no profile.
@MainActor @Observable final class CareerModel {
    private let store: WorkspaceStore
    private let cloud: CloudModel
    /// What the cloud said the last time it was told.
    private(set) var status: CareerStatus? { didSet { if let counts = status?.counts { self.counts = counts } } }
    private(set) var problem: String?
    private(set) var isWorking = false
    /// The cloud is looking for roles because it was asked to (`runNow`), not only being told the settings.
    private(set) var isRunning = false
    /// Whether the cloud was told, in this run of the app, that the feature is on, so that turning it off is told too.
    @ObservationIgnored private var cloudHoldsProfile = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false

    // MARK: The roles (the Feed's Career Discovery page)

    /// The roles under `filter` and `search`, as the page shows them, the strongest first.
    private(set) var roles: [CareerRole] = []
    /// Roles by filter: read with the list and with the status, and kept up to date here as roles are saved, dismissed or seen, so the badge and the filters agree.
    private(set) var counts: CareerCounts?
    private(set) var hasLoaded = false
    private(set) var pageProblem: String?
    var filter: CareerFilter = .new { didSet { if filter != oldValue { loadRoles() } } }
    var search = "" { didSet { if search != oldValue { searchSoon() } } }
    @ObservationIgnored private var loadCount = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Invented roles in place of the cloud's (`-devCareerPage`), so that the page can be looked at without a cloud.
    @ObservationIgnored private var offline: [CareerRole]?

    private static let notConnected = "Connect to the cloud first: its address and this Mac’s device token."

    init(store: WorkspaceStore, cloud: CloudModel) {
        self.store = store
        self.cloud = cloud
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

    /// What is new, for the badge.
    var newCount: Int { counts?.new ?? 0 }

    /// The app came to the front: the status is read again, which brings the counts up to date (a run, or the phone, may have changed them).
    func refreshStatus() {
        guard offline == nil, settings.enabled, !isWorking, let client = cloud.careerSync() else { return }
        Task { if let status = try? await client.status() { self.status = status } }
    }

    /// The page was opened, or the app came to the front with it open, or a filter or search changed: the list is read again.
    func loadRoles() {
        guard settings.enabled else { return }
        loadCount += 1
        let token = loadCount, filter = filter, search = search
        if let offline { show(CareerRoles.local(offline, filter: filter, search: search)); return }
        guard let client = cloud.careerSync() else { pageProblem = Self.notConnected; return }
        Task {
            do {
                let answer = try await client.roles(filter, search: search)
                guard token == loadCount else { return }
                show(answer)
            } catch {
                guard token == loadCount else { return }
                pageProblem = error.localizedDescription
            }
        }
    }

    private func show(_ answer: CareerRoles) {
        roles = answer.roles
        counts = answer.counts
        hasLoaded = true
        pageProblem = nil
    }

    private func searchSoon() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.loadRoles()
        }
    }

    /// The page was left: the roles that were on it are seen, in the cloud, so that the badge and the New filter agree on every device.
    func pageLeft() {
        let unseen = roles.filter { !$0.seen }
        guard !unseen.isEmpty else { return }
        for role in unseen { apply(role, keepsShown: true) { $0.seen = true } }
        guard offline == nil, let client = cloud.careerSync() else { return }
        let ids = unseen.map(\.id)
        Task { if let counts = try? await client.markSeen(ids) { self.counts = counts } }
    }

    /// Save, Dismiss, or put back: shown at once (the card leaves a list it no longer belongs to), told to the cloud after, and read again if the cloud refuses.
    func act(on role: CareerRole, _ state: CareerUserState) {
        let client = cloud.careerSync()
        guard offline != nil || client != nil else { pageProblem = Self.notConnected; return }      // never changed here alone, to come back on the next read
        apply(role) { $0.userState = state; $0.seen = true }
        guard offline == nil, let client else { return }
        Task {
            do { counts = try await client.act(on: role.id, state).counts }
            catch { pageProblem = error.localizedDescription; loadRoles() }
        }
    }

    /// One role changed: the counts follow, and so does the list, which drops a card that no longer belongs to it (unless `keepsShown`: the page is being left, and what was on it stays as it was).
    private func apply(_ role: CareerRole, keepsShown: Bool = false, _ change: (inout CareerRole) -> Void) {
        var changed = role
        change(&changed)
        counts?.replace(role, with: changed)
        if let index = offline?.firstIndex(where: { $0.id == role.id }) { offline?[index] = changed }
        if let index = roles.firstIndex(where: { $0.id == role.id }) {
            if keepsShown || changed.matches(filter) { roles[index] = changed } else { roles.remove(at: index) }
        }
    }

    /// Loads invented roles in place of the cloud's (`-devCareerPage`).
    func useOfflineRoles(_ roles: [CareerRole], status: CareerStatus? = nil) {
        offline = roles
        if let status { self.status = status }
        counts = CareerCounts(of: roles)
        loadRoles()
    }

    /// Deletes what discovery found (not the profile): the roles and what each source said.
    func deleteRoles() {
        work(running: false) { client, _ in
            try await client.deleteRoles()
            self.roles = []
            self.counts = CareerCounts()
            self.status = try await client.status()
        }
    }

    /// Asks the cloud to look now, with the settings as they are here: they are told first, so what it reads is what is set, and its status is read after.
    func runNow() {
        guard settings.enabled, !isWorking else { return }
        work(running: true) { client, settings in
            self.status = try await client.push(settings)
            self.cloudHoldsProfile = true
            _ = try await client.runNow()
            self.status = try await client.status()
            if self.hasLoaded { self.loadRoles() }      // the page, if it has been open, shows what the run found
        }
    }

    private func pushSoon(after delay: Duration) {
        guard offline == nil, settings.enabled || cloudHoldsProfile else { return }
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
            self.status = try await client.push(settings)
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
