import Foundation

/// How a sync went: a warning is one that held something back or stopped early.
nonisolated enum GranolaSyncStatus: String, Codable, Equatable, Sendable { case success, warning, error }

/// What one sync did, and the sentence it is shown as.
nonisolated struct GranolaSyncReport: Equatable, Sendable {
    var inserted = 0
    var updated = 0
    var skipped = 0
    var failed = 0
    /// Meetings imported although Granola listed no participants to check them against.
    var unknownOwner = 0
    var undated = 0
    var ownerFilterState = GranolaOwnerFilterState.applied
    var detailsRateLimited = false
    var message = ""

    /// The sentence the report is shown as: what was done, then what the person should know.
    static func make(inserted: Int, updated: Int, skipped: Int, failed: Int, unknownOwner: Int, undated: Int, ownerFilterState: GranolaOwnerFilterState, detailsRateLimited: Bool) -> GranolaSyncReport {
        var report = GranolaSyncReport(inserted: inserted, updated: updated, skipped: skipped, failed: failed, unknownOwner: unknownOwner, undated: undated, ownerFilterState: ownerFilterState, detailsRateLimited: detailsRateLimited)
        var parts: [String] = []
        if inserted > 0 { parts.append("added \(inserted) meeting\(inserted == 1 ? "" : "s")") }
        if updated > 0 { parts.append("updated \(updated)") }
        if skipped > 0 { parts.append("skipped \(skipped)") }
        if failed > 0 { parts.append("failed \(failed)") }
        var message = parts.isEmpty ? "Granola sync complete." : "Granola sync complete: \(parts.joined(separator: ", "))."
        if detailsRateLimited { message += " Granola rate-limited its meeting list, so this run stopped early and synced only part of it. Later syncs pick up more as the limit recovers." }
        switch ownerFilterState {
        case .noIdentity: message += " Some meetings were not labelled by Granola and your account is not identified, so those were held back. Reconnect Granola in Settings and the next sync backfills them."
        case .identityUnmatched: message += " Your Granola account matched none of the meetings Granola left unlabelled, so those were held back. Granola is probably listing you under a different name than your account profile; reconnect Granola to refresh it."
        case .applied: break
        }
        if unknownOwner > 0 { message += " Granola listed no participants for \(unknownOwner) meeting\(unknownOwner == 1 ? "" : "s"), so \(unknownOwner == 1 ? "it was" : "they were") imported without an owner check." }
        if undated > 0 { message += " Granola returned no usable date for \(undated) meeting\(undated == 1 ? "" : "s"); skipped to avoid incorrect dates." }
        report.message = message
        return report
    }

    static func empty(_ message: String) -> GranolaSyncReport { var report = GranolaSyncReport(); report.message = message; return report }

    /// A run that held something back or stopped early is a warning, not a success.
    var status: GranolaSyncStatus {
        unknownOwner > 0 || undated > 0 || ownerFilterState != .applied || detailsRateLimited ? .warning : .success
    }
}

/// Granola throttles per account, so a throttled answer is asked for again after a wait that grows each time.
nonisolated struct GranolaRetryPolicy: Sendable {
    var attempts: Int
    var baseMs: Double
    var maxMs: Double

    static let details = GranolaRetryPolicy(attempts: 4, baseMs: 2_000, maxMs: 20_000)
    static let transcript = GranolaRetryPolicy(attempts: 3, baseMs: 3_000, maxMs: 30_000)
    static let attachments = transcript
}

nonisolated enum GranolaRetry {
    /// Only throttles are retried; any other answer, good or bad, is returned at once. `throttle` returns Granola's throttle
    /// text, which may name a wait to honour. `throttled` is true when every attempt was throttled, so the caller should stop
    /// asking for now.
    static func throttled<T>(
        _ policy: GranolaRetryPolicy, pause: (Double) async -> Void, onRetry: ((Double) -> Void)? = nil,
        throttle: (T) -> String?, request: () async throws -> T
    ) async rethrows -> (result: T, throttled: Bool) {
        var result = try await request()
        var attempt = 1
        while attempt < policy.attempts {
            guard let text = throttle(result) else { return (result, false) }
            let wait = min(max(GranolaTranscript.retryAfterMs(text), policy.baseMs * pow(2, Double(attempt - 1))), policy.maxMs)
            onRetry?(wait)
            await pause(wait)
            result = try await request()
            attempt += 1
        }
        return (result, throttle(result) != nil)
    }
}
