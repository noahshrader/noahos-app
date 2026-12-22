import Foundation

/// The development plan, as far as Progress reads it: its areas of improvement, ranked, which the chart is drawn from. Read
/// from the plan note itself, so that changing the plan changes the chart without waiting for the next goals check.
nonisolated enum GoalsPlan {
    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{2,3})\s+areas of improvement\s*$"#, options: .caseInsensitive)
    private static let anyHeading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})\s+.+$"#)
    private static let areaColumns: Set = ["area", "name", "category"]
    private static let placementColumns: Set = ["placement", "rank", "priority", "focus", "focus number", "focus #"]
    private static let notesColumns: Set = ["notes", "note", "why", "reason", "rationale"]

    /// The plan to use out of the notes in the planner folder: a pinned one before any other (the person has marked it as theirs), then one for `year`, then
    /// the first by title. A note about the daily regimen is not a plan.
    static func note(among notes: [NoteRecord], year: Int, pinned: Set<String>) -> NoteRecord? {
        let plans = notes.filter { $0.title.localizedCaseInsensitiveContains("development plan") && !$0.title.localizedCaseInsensitiveContains("daily regimen") }
        func rank(_ note: NoteRecord) -> (Int, Int, String) { (pinned.contains(note.id) ? 0 : 1, note.title.contains(String(year)) ? 0 : 1, note.title) }
        return plans.min { rank($0) < rank($1) }
    }

    /// The rows of the first table under the plan's "Areas of Improvement" heading, best first. An area's weight is how many areas
    /// rank below it, and itself.
    static func areas(in markdown: String) -> [GoalsDashboard.Area] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let section = section(of: lines), let table = firstTable(in: section) else { return [] }
        let header = table.rows[0].map { $0.lowercased() }
        guard let areaColumn = header.firstIndex(where: areaColumns.contains), let placementColumn = header.firstIndex(where: placementColumns.contains) else { return [] }
        let notesColumn = header.firstIndex(where: notesColumns.contains)
        let ranked: [(area: String, placement: Int, notes: String?)] = table.rows.dropFirst().compactMap { row in
            let area = clean(row[areaColumn])
            guard !area.isEmpty, let placement = Int(row[placementColumn].trimmingCharacters(in: .whitespaces)), placement > 0 else { return nil }
            let notes = notesColumn.map { clean(row[$0]) }
            return (area, placement, notes?.isEmpty == false ? notes : nil)
        }.sorted { $0.placement < $1.placement }
        return ranked.map { .init(area: $0.area, placement: $0.placement, weight: max(1, ranked.count - $0.placement + 1), notes: $0.notes) }
    }

    /// The lines under the heading, up to the next of its level or above.
    private static func section(of lines: [String]) -> [String]? {
        func level(_ line: String, _ pattern: NSRegularExpression) -> Int? {
            let range = NSRange(location: 0, length: (line as NSString).length)
            return pattern.firstMatch(in: line, range: range).map { (line as NSString).substring(with: $0.range(at: 1)).count }
        }
        guard let start = lines.firstIndex(where: { level($0, heading) != nil }), let depth = level(lines[start], heading) else { return nil }
        let rest = lines[(start + 1)...]
        let end = rest.firstIndex { level($0, anyHeading).map { $0 <= depth } ?? false } ?? lines.endIndex
        return Array(lines[(start + 1)..<end])
    }

    private static func firstTable(in lines: [String]) -> MarkdownTable? {
        guard let start = lines.indices.dropLast().first(where: {
            MarkdownTable.hasPipe(lines[$0]) && !lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("```") && MarkdownTable.alignments(ofDelimiter: lines[$0 + 1]) != nil
        }) else { return nil }
        let end = lines[(start + 2)...].firstIndex { !MarkdownTable.hasPipe($0) } ?? lines.endIndex
        return MarkdownTable.parse(Array(lines[start..<end]))
    }

    /// A cell's words: without the link, emphasis or code marks round them.
    private static func clean(_ cell: String) -> String {
        var text = cell
        for (pattern, template) in [(#"\[\[([^\]|]+)\|([^\]]+)\]\]"#, "$2"), (#"\[\[([^\]]+)\]\]"#, "$1"), (#"\[([^\]]+)\]\([^)]+\)"#, "$1"), (#"[`*_~=]"#, ""), (#"\s+"#, " ")] {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
}

/// What Progress shows: the progress note as the goals check left it, with the chart's areas from the plan itself.
nonisolated enum GoalsContent: Equatable, Sendable {
    /// There is no progress note: no goals check has been made.
    case missing
    /// The progress note is in the vault and its text is not read yet (a vault shown from its snapshot, which has no text, while it is scanned): nothing is said of it until it is.
    case loading
    /// The progress note is there, and the view cannot read it (what is wrong with it, in words).
    case unreadable(String)
    /// The areas of improvement are ranked, the first priority first.
    case ready(GoalsDashboard, areas: [GoalsDashboard.Area])

    /// `progress` is the progress note's text, if there is a note; `plan` gives the development plan's text for a year. `read` reads the note (a caller that asks often keeps
    /// what it read: `VaultCore.goalsContent`).
    static func make(progress: String?, read: (String) -> GoalsProgressNote.Reading = GoalsProgressNote.read, plan: (_ year: Int) -> String?) -> GoalsContent {
        guard let progress else { return .missing }
        switch read(progress) {
        case .unreadable(let problem): return .unreadable(problem)
        case .ready(let dashboard):
            let year = dashboard.developmentPlan?.year ?? Int(dashboard.periodEnd.prefix(4)) ?? 0
            let live = plan(year).map(GoalsPlan.areas(in:)) ?? []
            let areas = live.isEmpty ? dashboard.developmentPlan?.areasOfImprovement ?? [] : live
            return .ready(dashboard, areas: areas.sorted { $0.placement < $1.placement })
        }
    }

    /// When the goals check last wrote its results, which the Progress row shows under its title as a note's row shows its date; nil if it has not.
    var updated: Date? {
        if case .ready(let dashboard, _) = self { GoalsDates.date(dashboard.generatedAt) } else { nil }
    }

    /// What Progress shows for a vault: the progress note and the development plan as the index last read them; `loading` while a scan (`isScanning`) has yet to read a note
    /// that is known (one iCloud has not downloaded is not read at all, and one that cannot be read is not read by the scan that has finished: both are `missing`).
    static func make(index: VaultIndex, state: VaultState, isScanning: Bool = false, read: (String) -> GoalsProgressNote.Reading = GoalsProgressNote.read) -> GoalsContent {
        let path = state.goals.progressNote
        if isScanning, index.texts[path] == nil, let note = index.notesByID[path], !note.contentSkipped { return .loading }
        return make(progress: index.texts[path], read: read) { year in
            state.planNote(in: index, year: year).flatMap { index.texts[$0.id] }
        }
    }

    /// The notes Progress is made from: the progress note, and this year's development plan. What a vault shown from its snapshot reads first (`VaultCore.readGoalsNotes`).
    static func sources(index: VaultIndex, state: VaultState, year: Int = Calendar.current.component(.year, from: Date())) -> Set<String> {
        var ids: Set<String> = [state.goals.progressNote]
        if let plan = state.planNote(in: index, year: year) { ids.insert(plan.id) }
        return ids
    }
}
