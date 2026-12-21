import Foundation

/// What a watcher saw change under a vault, after a quiet period, said in the way that tells a screen how little it has to look at again: the notes
/// whose own files changed (which are read alone, `VaultIndex.reconciling`), the settings file, or something that only a scan of the whole vault
/// can account for (a folder, a file that is not a note, an iCloud stub, events the system dropped). One policy, for both watchers.
nonisolated struct VaultChanges: Sendable, Equatable {
    /// The ids of notes that may have changed, been made or gone: a file of one note each.
    var notes: Set<String> = []
    /// `.noahos/state.json`, where the vault's settings are, changed.
    var settings = false
    /// Something else changed, or too much to say which: the vault is to be scanned.
    var needsScan = false

    /// More notes than this at once (a sync, a `git pull`) is a job for a scan.
    static let mostNotesRead = 20

    var isEmpty: Bool { notes.isEmpty && !settings && !needsScan }
    /// Whether the notes are to be read one by one: there are some, and not too many, and nothing else needs the scan anyway.
    var readsNotesAlone: Bool { !needsScan && !notes.isEmpty && notes.count <= Self.mostNotesRead }

    static let everything = VaultChanges(needsScan: true)

    mutating func formUnion(_ other: VaultChanges) {
        notes.formUnion(other.notes)
        settings = settings || other.settings
        needsScan = needsScan || other.needsScan
    }

    /// Takes in a change to the file or folder at `components` (its path below the vault's root). `isFolder` is whether it is not a file.
    mutating func add(components: [String], isFolder: Bool) {
        guard let last = components.last else { needsScan = true; return }      // the vault itself
        if components == [".noahos", "state.json"] { settings = true; return }
        guard VaultIndexer.isListed(components) else { return }
        if isFolder { needsScan = true; return }
        let isNote = (last as NSString).pathExtension.lowercased() == "md"
        if isNote { notes.insert(components.joined(separator: "/")) } else { needsScan = true }   // a stub (`.Note.md.icloud`) and an attachment are not a note's file
    }
}
