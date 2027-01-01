import Foundation
import Observation

/// What Career Discovery's page reads and does, on the Mac and on the phone: the cloud's status (for the badge and the top line), the roles under a filter and a search, and Save, Dismiss and
/// seen, and telling the cloud a change of settings made on the phone. It is given whether the feature is on and how to reach the cloud, so the same page works wherever a device is paired with it.
@MainActor @Observable final class CareerFeed {
    private let isEnabled: () -> Bool
    private let sync: () -> CareerSync?

    /// What the cloud said the last time it was asked or told.
    var status: CareerStatus? { didSet { if let counts = status?.counts { self.counts = counts } } }
    /// The roles under `filter` and `search`, as the page shows them, the strongest first.
    private(set) var roles: [CareerRole] = []
    /// Roles by filter: read with the list and with the status, and kept up to date here as roles are saved, dismissed or seen, so the badge and the filters agree.
    private(set) var counts: CareerCounts?
    private(set) var hasLoaded = false
    private(set) var problem: String?
    var filter: CareerFilter = .new { didSet { if filter != oldValue { loadRoles() } } }
    var search = "" { didSet { if search != oldValue { searchSoon() } } }
    @ObservationIgnored private var loadCount = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var told: Task<Void, Never>?
    /// Whether the cloud was told, by this device in this run of the app, that the feature is on, so that turning it off is told too.
    @ObservationIgnored private var cloudHoldsProfile = false
    /// Invented roles in place of the cloud's (`-devCareerPage`), so that the page can be looked at without a cloud.
    @ObservationIgnored private(set) var offline: [CareerRole]?

    static let notConnected = "Connect to the cloud first."

    init(isEnabled: @escaping () -> Bool, sync: @escaping () -> CareerSync?) {
        self.isEnabled = isEnabled
        self.sync = sync
    }

    /// The settings the person changed on this device (the phone's Settings page) are told to the cloud: while the feature is on, once the person has stopped editing, and once when it is turned
    /// off, after which the cloud holds no profile. Nothing is sent for a feature that was never on. The Mac's `CareerModel` does the same for its own changes. What is not told (no connection, or
    /// the cloud refused) is told with the next change.
    func tell(_ settings: CareerSettings) {
        guard offline == nil, settings.enabled || cloudHoldsProfile else { return }
        told?.cancel()
        told = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, let client = self.sync() else { return }
            if let status = try? await client.push(settings) {
                self.cloudHoldsProfile = settings.enabled
                self.status = status
            }
        }
    }

    /// What is new, for the badge.
    var newCount: Int { counts?.new ?? 0 }

    /// The app came to the front: the status is read again, which brings the counts up to date (a run, or another device, may have changed them).
    func refreshStatus() {
        guard offline == nil, isEnabled(), let client = sync() else { return }
        Task { if let status = try? await client.status() { self.status = status } }
    }

    /// The page was opened, or the app came to the front with it open, or a filter or search changed: the list is read again.
    func loadRoles() {
        guard isEnabled() else { return }
        loadCount += 1
        let token = loadCount, filter = filter, search = search
        if let offline { show(CareerRoles.local(offline, filter: filter, search: search)); return }
        guard let client = sync() else { problem = Self.notConnected; return }
        Task {
            do {
                let answer = try await client.roles(filter, search: search)
                guard token == loadCount else { return }
                show(answer)
            } catch {
                guard token == loadCount else { return }
                problem = error.localizedDescription
            }
        }
    }

    private func show(_ answer: CareerRoles) {
        roles = answer.roles
        counts = answer.counts
        hasLoaded = true
        problem = nil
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
        guard offline == nil, let client = sync() else { return }
        let ids = unseen.map(\.id)
        Task { if let counts = try? await client.markSeen(ids) { self.counts = counts } }
    }

    /// Save, Dismiss, or put back: shown at once (the card leaves a list it no longer belongs to), told to the cloud after, and read again if the cloud refuses.
    func act(on role: CareerRole, _ state: CareerUserState) {
        let client = sync()
        guard offline != nil || client != nil else { problem = Self.notConnected; return }      // never changed here alone, to come back on the next read
        apply(role) { $0.userState = state; $0.seen = true }
        guard offline == nil, let client else { return }
        Task {
            do { counts = try await client.act(on: role.id, state).counts }
            catch { problem = error.localizedDescription; loadRoles() }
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

    /// The roles were deleted in the cloud.
    func clearRoles() {
        roles = []
        counts = CareerCounts()
    }

    /// Loads invented roles in place of the cloud's (`-devCareerPage`).
    func useOfflineRoles(_ roles: [CareerRole], status: CareerStatus? = nil) {
        offline = roles
        if let status { self.status = status }
        counts = CareerCounts(of: roles)
        loadRoles()
    }
}
