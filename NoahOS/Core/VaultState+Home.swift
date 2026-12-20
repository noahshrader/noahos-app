import Foundation

nonisolated extension VaultState {
    /// The sections of Home that are rolled up, by title. Home is the page of the goals note's results, so its sections are kept as that note's folded headings
    /// are (`foldedHeadings`): in the vault's settings, so that the Mac and the phone agree, merged as a note's are, and following the note when it is
    /// renamed. (A title is not the key of an editor fold, `level|text|n`, so the two never meet.)
    var foldedHomeSections: Set<String> { foldedHeadings(in: goals.progressNote) }

    /// Rolls the section up, or opens it.
    mutating func toggleHomeSection(_ title: String) {
        var keys = foldedHomeSections
        if keys.remove(title) == nil { keys.insert(title) }
        setFoldedHeadings(keys, in: goals.progressNote)
    }
}
