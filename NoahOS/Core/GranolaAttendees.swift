import Foundation

/// Links a meeting's attendees to the notes about them: a note lists the people's email addresses in its front matter
/// (`emails: ada@example.com`, `emails: [a@x.com, b@y.com]` or a `- a@x.com` list), and an attendee with one of those
/// addresses is written as a link to the note.
nonisolated enum GranolaAttendees {
    private static let emailsLine = GranolaPattern("^emails:[ \\t]*(.*)$")
    private static let listItem = GranolaPattern("^[ \\t]+-[ \\t]+(.+?)[ \\t]*$")
    private static let quotes = CharacterSet(charactersIn: "\"' ")

    /// The addresses (lowercased) in the front matter of `text`, which has none unless it opens with `---`.
    static func emails(in text: String) -> [String] {
        guard text.hasPrefix("---") else { return [] }
        let lines = GranolaText.normalizeLineEndings(text).components(separatedBy: "\n").dropFirst()
        var found: [String] = []
        var inList = false
        for line in lines {
            if line.hasPrefix("---") { break }
            if let inline = emailsLine.firstMatch(in: line)?[1] {
                inList = inline.trimmingCharacters(in: .whitespaces).isEmpty
                found += inline.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")).split(separator: ",").map { String($0).trimmingCharacters(in: quotes).lowercased() }
            } else if inList, let item = listItem.firstMatch(in: line)?[1] {
                found.append(item.trimmingCharacters(in: quotes).lowercased())
            } else if inList, !line.trimmingCharacters(in: .whitespaces).isEmpty, !line.hasPrefix(" "), !line.hasPrefix("\t") {
                inList = false
            }
        }
        var seen = Set<String>()
        return found.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Note names by the email addresses they list. Where two notes list one address, the first (in `notes` order) keeps it.
    static func index(of notes: [(name: String, text: String)]) -> [String: String] {
        var index: [String: String] = [:]
        for note in notes { for email in emails(in: note.text) where index[email] == nil { index[email] = note.name } }
        return index
    }
}
