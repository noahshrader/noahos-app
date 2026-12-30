import Foundation

/// A task the weekly goals check suggests (`GoalsDashboard.suggestedTasks`): a short title that starts with a verb, and notes with the context behind it. The Tasks view
/// shows the ones not yet added or dismissed (`WorkspaceState.usedSuggestions`) and not already like a reminder (`shown`), at the top, to be put on a day.
nonisolated struct TaskSuggestion: Decodable, Equatable, Hashable, Sendable, Identifiable {
    let title: String
    var notes = ""

    /// The same task under the same words, however it is cased or punctuated: what is kept once it is added or dismissed, so a check that suggests it again does not bring it back.
    var id: String { Self.key(title) }
    /// What a suggestion is dragged as, onto a day (`TasksModel.drop`), told apart from a reminder's id, which is dragged the same way.
    var dragID: String { "suggestion:" + id }

    init(title: String, notes: String = "") {
        self.title = title
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey { case title, notes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = (try c.decodeIfPresent(String.self, forKey: .title) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)      // one with none is left out (`shown`), not the whole check
        notes = (try c.decodeIfPresent(String.self, forKey: .notes) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The suggestions to show: those with a title, each once, none already used, and none like a reminder there is (`isLike`), in the check's order.
    static func shown(_ suggestions: [TaskSuggestion], used: Set<String> = [], reminders: [String] = []) -> [TaskSuggestion] {
        var seen = Set<String>()
        return suggestions.filter { suggestion in
            guard !suggestion.id.isEmpty, !used.contains(suggestion.id), seen.insert(suggestion.id).inserted else { return false }
            return !reminders.contains { isLike(suggestion.title, $0) }
        }
    }

    /// Whether two titles name the same task: the same words, or the words that carry meaning in the shorter (two or more of them) nearly all in the longer, so that
    /// "Send Brit the filter mockup" is like "Send the filter nesting mockup to Brit", and "Update Jira" is not like "Update the budget".
    static func isLike(_ a: String, _ b: String) -> Bool {
        let keyA = key(a), keyB = key(b)
        if !keyA.isEmpty && keyA == keyB { return true }
        let wordsA = significantWords(a), wordsB = significantWords(b)
        let (shorter, longer) = wordsA.count <= wordsB.count ? (wordsA, wordsB) : (wordsB, wordsA)
        guard shorter.count >= 2 else { return false }
        return Double(shorter.intersection(longer).count) / Double(shorter.count) >= 0.8
    }

    /// The title's words in lower case, letters and digits only, one space between them.
    static func key(_ title: String) -> String { words(title).joined(separator: " ") }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The words that tell one task from another: three letters or more, and not the small words every sentence has.
    private static func significantWords(_ text: String) -> Set<String> {
        Set(words(text).filter { $0.count >= 3 && !stopWords.contains($0) })
    }

    private static let stopWords: Set<String> = ["the", "and", "for", "with", "from", "into", "onto", "that", "this", "then", "than", "about", "your", "you", "our", "its", "has", "have", "are", "was", "were", "not", "yet", "any", "all", "out", "off", "over", "back", "before", "after"]
}
