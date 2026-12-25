import UIKit

/// Work that has to finish although the app is leaving the front: the system is asked to keep the app running until it is done, or until it takes the time back (a few
/// seconds at most), when what is left waits for the app to come back.
@MainActor enum BackgroundWork {
    static func keepRunning(_ name: String, until work: @escaping @MainActor () async -> Void) {
        let assertion = Assertion()
        assertion.identifier = UIApplication.shared.beginBackgroundTask(withName: name) { assertion.end() }
        Task { await work(); assertion.end() }
    }

    /// The system's token for the time asked for, which is given back once, by whichever of the work and the system's call comes first.
    private final class Assertion {
        var identifier = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard identifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }
    }
}
