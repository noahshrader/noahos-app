import Foundation

nonisolated extension VaultState {
    /// The sections of the Progress view that are rolled up, by title. Progress is the page of the goals note's results, so its sections are kept as that note's folded headings
    /// are (`foldedHeadings`): in the vault's settings, so that the Mac and the phone agree, merged as a note's are, and following the note when it is
    /// renamed. (A title is not the key of an editor fold, `level|text|n`, so the two never meet.)
    var foldedProgressSections: Set<String> { foldedHeadings(in: goals.progressNote) }

    /// Rolls the section up, or opens it.
    mutating func toggleProgressSection(_ title: String) {
        var keys = foldedProgressSections
        if keys.remove(title) == nil { keys.insert(title) }
        setFoldedHeadings(keys, in: goals.progressNote)
    }
}
