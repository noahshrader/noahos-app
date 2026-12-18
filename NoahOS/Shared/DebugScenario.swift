#if DEBUG
import Foundation

/// Counts and prints the checks of a debug scenario.
@MainActor final class Scenario {
    private var failed = 0
    func check(_ name: String, _ ok: Bool) {
        if !ok { failed += 1 }
        FileHandle.standardError.write(Data("SCENARIO \(ok ? "PASS" : "FAIL") \(name)\n".utf8))
    }
    func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return done()
    }
    func finish() -> Never {
        FileHandle.standardError.write(Data("SCENARIO DONE failed=\(failed)\n".utf8))
        exit(failed == 0 ? 0 : 1)
    }
}
#endif
