import Foundation

/// The year's signals as the Goals view lists them: each starts with `Aligned:` or `Drifting:`, and is shown under that word.
nonisolated enum GoalsSignals {
    struct Group: Equatable, Sendable, Identifiable {
        /// "Aligned" or "Drifting"; nil for signals that start with neither.
        let label: String?
        let items: [String]
        var id: String { label ?? "" }
    }

    /// Aligned first, then drifting, each in the order written, then what started with neither word. If none did, they are one list.
    static func groups(_ signals: [String]) -> [Group] {
        var aligned: [String] = [], drifting: [String] = [], other: [String] = []
        for signal in signals {
            let text = signal.trimmingCharacters(in: .whitespacesAndNewlines)
            if let body = body(of: text, after: "aligned:") { aligned.append(body) }
            else if let body = body(of: text, after: "drifting:") { drifting.append(body) }
            else { other.append(signal) }
        }
        let labelled = [Group(label: "Aligned", items: aligned), Group(label: "Drifting", items: drifting)].filter { !$0.items.isEmpty }
        if labelled.isEmpty { return other.isEmpty ? [] : [Group(label: nil, items: other)] }
        return labelled + (other.isEmpty ? [] : [Group(label: nil, items: other)])
    }

    private static func body(of text: String, after prefix: String) -> String? {
        guard text.lowercased().hasPrefix(prefix) else { return nil }
        let body = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }
}

/// The dates the goals check writes (`2026-12-07`, and an ISO 8601 time for when it was made) as the Goals view shows them.
nonisolated enum GoalsDates {
    private static func day(_ iso: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: iso)
    }

    /// `Dec 7 – Dec 13`; a day that is not one is shown as it was written.
    static func range(_ start: String, _ end: String, locale: Locale = .current) -> String {
        func short(_ iso: String) -> String { day(iso).map { $0.formatted(Date.FormatStyle(locale: locale).month(.abbreviated).day()) } ?? iso }
        return "\(short(start)) – \(short(end))"
    }

    /// `Dec 14, 2026 at 1:29 PM`, in the person's time zone; "Never" if there is no time or it cannot be read.
    static func timestamp(_ iso: String?, locale: Locale = .current) -> String {
        guard let iso else { return "Never" }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = withFraction.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else { return "Never" }
        return date.formatted(Date.FormatStyle(locale: locale).month(.abbreviated).day().year().hour().minute())
    }
}
