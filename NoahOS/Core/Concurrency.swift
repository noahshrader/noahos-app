import Foundation

/// Runs `work` (file reads and writes, a scan) off the main actor, at the priority a person waiting for it is owed, and gives back what it
/// returns. The one way the apps do blocking work: a view or a model that waits on it stays responsive.
nonisolated func offMain<T: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () -> T) async -> T {
    await Task.detached(priority: priority, operation: work).value
}

/// `offMain` for work that can throw.
nonisolated func offMain<T: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached(priority: priority, operation: work).value
}

/// Runs an action once, `delay` after the last time it was asked for: each `schedule` replaces the one before it, and `cancel` drops it. For what
/// should wait for a pause (typing, a burst of change notifications) before it is done.
@MainActor final class Debouncer {
    private var task: Task<Void, Never>?

    func schedule(after delay: Duration, _ action: @escaping @MainActor () async -> Void) {
        task?.cancel()
        task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await action()
        }
    }

    func cancel() { task?.cancel(); task = nil }
}
