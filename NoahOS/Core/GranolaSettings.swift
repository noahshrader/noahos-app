import Foundation

/// How often a connected Granola account is synced by itself.
nonisolated enum GranolaSyncInterval: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual
    case startup
    case every15Minutes = "15m"
    case every30Minutes = "30m"
    case every60Minutes = "60m"
    case every12Hours = "12h"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: "Manual only"
        case .startup: "Sync on startup only"
        case .every15Minutes: "Every 15 minutes"
        case .every30Minutes: "Every 30 minutes"
        case .every60Minutes: "Every 60 minutes"
        case .every12Hours: "Every 12 hours"
        }
    }

    /// The wait between syncs; nil when the app syncs at most once, when it starts.
    var seconds: TimeInterval? {
        switch self {
        case .manual, .startup: nil
        case .every15Minutes: 15 * 60
        case .every30Minutes: 30 * 60
        case .every60Minutes: 60 * 60
        case .every12Hours: 12 * 60 * 60
        }
    }

    /// Whether a sync runs when the app starts.
    var syncsOnStartup: Bool { self != .manual }
}

/// How far back each sync looks for meetings. The raw value is what Granola's `list_meetings` takes.
nonisolated enum GranolaTimeRange: String, Codable, CaseIterable, Identifiable, Sendable {
    case thisWeek = "this_week"
    case lastWeek = "last_week"
    case last30Days = "last_30_days"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thisWeek: "This week"
        case .lastWeek: "Last week"
        case .last30Days: "Last 30 days"
        }
    }
}

/// The Granola settings a person can change. They belong to the workspace, so they are kept in its state file; what is private to
/// this Mac (the sign-in) is not here. Everything else about a sync is fixed: meetings someone else recorded are skipped,
/// attendees are linked to their notes by email, and an automatic sync leaves a note that is already there alone (the Sync
/// button refreshes it).
nonisolated struct GranolaSettings: Codable, Equatable, Sendable {
    static let defaultFolder = "Meetings"

    var enabled = false
    var interval = GranolaSyncInterval.every15Minutes
    var timeRange = GranolaTimeRange.last30Days
    /// Workspace-relative folder each meeting is written to as its own note.
    var meetingsFolder = GranolaSettings.defaultFolder

    init() {}

    /// Any key that is missing, or holds something this version does not know, keeps its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        interval = (try? c.decodeIfPresent(GranolaSyncInterval.self, forKey: .interval)) ?? interval
        timeRange = (try? c.decodeIfPresent(GranolaTimeRange.self, forKey: .timeRange)) ?? timeRange
        meetingsFolder = try c.decodeIfPresent(String.self, forKey: .meetingsFolder) ?? meetingsFolder
    }

    /// `meetingsFolder` as a clean workspace-relative path: no empty, `.` or `..` parts, so it cannot point outside the workspace.
    var folderPath: String {
        let parts = meetingsFolder.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        return parts.isEmpty ? Self.defaultFolder : parts.joined(separator: "/")
    }
}
