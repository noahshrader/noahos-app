import Foundation

/// A count and what it counts, said right for one and for many ("1 meeting", "3 meetings"): the one place a message decides between them.
nonisolated enum Plural {
    /// `n` with `noun`, which takes an "s" unless `plural` is given.
    static func count(_ n: Int, _ noun: String, plural: String? = nil) -> String { "\(n) \(n == 1 ? noun : plural ?? noun + "s")" }

    /// `one` for 1, `other` for any other number: for the words around a count that change with it ("it was" and "they were").
    static func form(_ n: Int, one: String, other: String) -> String { n == 1 ? one : other }
}
