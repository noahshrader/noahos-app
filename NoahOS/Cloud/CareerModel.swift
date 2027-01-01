import Foundation
import Observation

/// Career Discovery's switch, from this Mac: keeps the cloud told of the settings (`CareerSync`) and what it says back. The settings themselves are the workspace's (`WorkspaceState.career`, so
/// the phone has them too); only a Mac pushes them. Nothing is sent while the feature is off and the cloud has never been told it was on; turning it off tells the cloud once, and the
/// cloud then holds no profile.
@MainActor @Observable final class CareerModel {
    private let store: WorkspaceStore
    private let cloud: CloudModel
    /// What the cloud said the last time it was told.
    private(set) var status: CareerStatus?
    private(set) var problem: String?
    private(set) var isWorking = false
    /// Whether the cloud was told, in this run of the app, that the feature is on, so that turning it off is told too.
    @ObservationIgnored private var cloudHoldsProfile = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false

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

    private func pushSoon(after delay: Duration) {
        guard settings.enabled || cloudHoldsProfile else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.push()
        }
    }

    private func push() {
        guard !isWorking else { runAgain = true; return }
        let settings = self.settings
        guard settings.enabled || cloudHoldsProfile else { return }
        guard let client = cloud.careerSync() else {
            problem = "Connect to the cloud first: its address and this Mac’s device token."
            return
        }
        isWorking = true
        task = Task {
            defer {
                isWorking = false
                if runAgain { runAgain = false; pushSoon(after: .seconds(1)) }
            }
            do {
                status = try await client.push(settings)
                cloudHoldsProfile = settings.enabled
                problem = nil
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
