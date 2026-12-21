#if DEBUG
import Foundation

/// Counts and prints the checks of a debug scenario.
@MainActor final class Scenario {
    private var failed = 0
    func check(_ name: String, _ ok: Bool) {
        if !ok { failed += 1 }
        FileHandle.standardError.write(Data("SCENARIO \(ok ? "PASS" : "FAIL") \(name)\n".utf8))
    }
    /// A check that `AUDIT-PLAN.md` says fails today (`plan`: the finding, such as C2): shown as OPEN while it fails and not counted. When it
    /// passes, that is a FAIL, so that whoever fixed it turns it into a `check`: this is how a phase knows its scenarios are done.
    func openIssue(_ name: String, plan: String, _ ok: Bool) {
        if ok { failed += 1 }
        FileHandle.standardError.write(Data("SCENARIO \(ok ? "FAIL (it passes now: make it a check)" : "OPEN") [\(plan)] \(name)\n".utf8))
    }
    func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool { await poll(seconds, everyMilliseconds: 50, done) }
    /// `wait`, asking every millisecond, for a timing that is to be exact to about that.
    func waitClosely(_ seconds: Double, _ done: () -> Bool) async -> Bool { await poll(seconds, everyMilliseconds: 1, done) }
    private func poll(_ seconds: Double, everyMilliseconds: Int, _ done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if done() { return true }; try? await Task.sleep(for: .milliseconds(everyMilliseconds)) }
        return done()
    }
    func finish() -> Never {
        FileHandle.standardError.write(Data("SCENARIO DONE failed=\(failed)\n".utf8))
        exit(failed == 0 ? 0 : 1)
    }
}
#endif
