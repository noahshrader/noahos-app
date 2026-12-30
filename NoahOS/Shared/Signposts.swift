import os

/// Signposts around what the person does and waits for (a scan, a rename, a trash, a note opening), so that Instruments' Points of Interest
/// shows where the time goes in a real workspace. They are cheap enough to leave in Release builds. The intervals are named `area.action`.
nonisolated enum Signposts {
    private static let signposter = OSSignposter(subsystem: "com.noahshrader.NoahOSNotes", category: .pointsOfInterest)

    /// An interval that has begun; `end()` ends it, once.
    struct Interval: Sendable {
        fileprivate let name: StaticString
        fileprivate let state: OSSignpostIntervalState
        func end() { Signposts.signposter.endInterval(name, state) }
    }

    static func begin(_ name: StaticString) -> Interval {
        Interval(name: name, state: signposter.beginInterval(name))
    }

    /// `begin`, with a word that says which kind (the rename or the move of one `note.relocate`).
    static func begin(_ name: StaticString, _ detail: String) -> Interval {
        Interval(name: name, state: signposter.beginInterval(name, "\(detail, privacy: .public)"))
    }

    /// Runs `body`, which is not asynchronous, inside an interval.
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let interval = begin(name)
        defer { interval.end() }
        return try body()
    }
}

extension Signposts {
    /// Runs `body`, which may wait, inside an interval, from the actor that calls it.
    @MainActor static func measuring<T>(_ name: StaticString, _ detail: String? = nil, _ body: () async -> T) async -> T {
        let interval = detail.map { begin(name, $0) } ?? begin(name)
        defer { interval.end() }
        return await body()
    }
}
