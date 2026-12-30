import Foundation

/// The index as it will be once a note has been renamed, moved, trashed or made, worked out from the index itself and not from a scan of the
/// disk, so that a screen can show the result in the same turn and the disk catch up behind it. Each is pure, and gives what a scan of the
/// workspace would (`WorkspaceIndexPatchingTests` compares them): every map that finds a note, the links, the backlinks, the folders and the tags.
/// The scan that follows confirms it; the dates of notes whose links were rewritten are the one thing it may differ in.
nonisolated extension WorkspaceIndex {
    /// Notes renamed or moved: `moves` maps each old id to its new id. What a rewrite of the links would do on disk (`NoteRenamer`) is done here
    /// to the notes that link to them, in memory. A move whose note is not here, or is there already under its new id (a scan has shown it),
    /// is skipped, so applying the same move twice is applying it once.
    func moving(_ moves: [String: String]) -> WorkspaceIndex {
        let moves = moves.filter { $0.key != $0.value && notesByID[$0.key] != nil }
        guard !moves.isEmpty else { return self }
        var index = self
        var rewritten: [String: String] = [:]          // note id (as it is now) -> its text with the links to a moved note pointing at its new id
        for source in Set(moves.keys.flatMap { backlinks[$0] ?? [] }).union(moves.keys) {
            guard let text = texts[source],
                  let updated = NoteRenamer.rewrite(text, sourceFolder: notesByID[source]?.folder ?? "", moves: moves, index: self) else { continue }
            rewritten[source] = updated
        }
        let now = Date()
        index.notes = notes.map { note in
            guard let newID = moves[note.id] else { return note.rewrittenIfNeeded(rewritten[note.id], at: now) }
            return note.moved(to: newID).rewrittenIfNeeded(rewritten[note.id], at: now)
        }
        for (old, new) in moves {
            index.unlist(notesByID[old]!)
            index.links[new] = index.links.removeValue(forKey: old)
            index.imageRefs[new] = index.imageRefs.removeValue(forKey: old)
            index.texts[new] = index.texts.removeValue(forKey: old)
            index.foldedTexts[new] = index.foldedTexts.removeValue(forKey: old)
            index.keptThumbnails[new] = index.keptThumbnails.removeValue(forKey: old)
        }
        let arrivals = Set(moves.values)
        for note in index.notes where arrivals.contains(note.id) { index.list(note) }
        for (source, text) in rewritten { _ = index.read(text, ofNote: moves[source] ?? source) }
        let names = Set(moves.flatMap { [PathKey.normalize(NotePath.title(of: $0.key)), PathKey.normalize(NotePath.title(of: $0.value))] })
        index.relist(from: self, moves: moves, gone: [], names: names, reset: arrivals.union(rewritten.keys.map { moves[$0] ?? $0 }))
        return index
    }

    /// Notes trashed (or otherwise gone).
    func removing(_ ids: Set<String>) -> WorkspaceIndex {
        let gone = ids.filter { notesByID[$0] != nil }
        guard !gone.isEmpty else { return self }
        var index = self
        index.notes.removeAll { gone.contains($0.id) }
        index.skippedContentCount -= gone.filter { notesByID[$0]?.contentSkipped == true }.count
        for id in gone {
            index.unlist(notesByID[id]!)
            index.links[id] = nil; index.imageRefs[id] = nil; index.texts[id] = nil; index.foldedTexts[id] = nil; index.keptThumbnails[id] = nil
        }
        index.relist(from: self, moves: [:], gone: gone, names: Set(gone.map { PathKey.normalize(NotePath.title(of: $0)) }), reset: [])
        return index
    }

    /// A note made, with its text (nil for one that was not read). One that is there already is replaced.
    func adding(_ record: NoteRecord, text: String?) -> WorkspaceIndex {
        var index = notesByID[record.id] == nil ? self : removing([record.id])
        let previous = index
        var record = record
        if let text { record = record.withTags(index.read(text, ofNote: record.id)) }
        index.notes.append(record)
        index.list(record)
        if record.contentSkipped { index.skippedContentCount += 1 }
        index.relist(from: previous, moves: [:], gone: [], names: [PathKey.normalize(record.title)], reset: [record.id])
        return index
    }

    /// A note whose file changed in place (the same id), with its text now (nil for one that is not on this device). A note that is not here is added.
    func replacing(_ record: NoteRecord, text: String?) -> WorkspaceIndex {
        guard let old = notesByID[record.id], let at = notes.firstIndex(where: { $0.id == record.id }) else { return adding(record, text: text) }
        var index = self, record = record
        if let text { record = record.withTags(index.read(text, ofNote: record.id)) }
        else { index.links[record.id] = nil; index.imageRefs[record.id] = nil; index.texts[record.id] = nil; index.foldedTexts[record.id] = nil }
        index.notes[at] = record
        index.notesByID[record.id] = record
        index.skippedContentCount += (record.contentSkipped ? 1 : 0) - (old.contentSkipped ? 1 : 0)
        index.relist(from: self, moves: [:], gone: [], names: [], reset: [record.id])      // its title is its id's: only what it links to may differ
        return index
    }

    /// The notes as their files are (`WorkspaceIndexer.readNote`, read alone), or nil if the index has them so already, and there is nothing to show.
    /// What a scan would find, for these notes, without the walk.
    func reconciling(_ readings: [String: WorkspaceIndexer.NoteReading]) -> WorkspaceIndex? {
        var index = self, changed = false
        for (id, reading) in readings.sorted(by: { $0.key < $1.key }) {
            switch reading {
            case .unchanged: continue
            case .absent: if index.notesByID[id] != nil { index = index.removing([id]); changed = true }
            case .changed(let note): index = index.replacing(note.record, text: note.text); changed = true
            }
        }
        return changed ? index : nil
    }

    /// The names, as bytes, that `mayName` looks for; none when a name is not plain, and then no link is ruled out.
    private struct Needles {
        let names: [[UInt8]], rulesOut: Bool
        init(_ names: Set<String>) {
            let bytes = names.map { Array($0.utf8) }
            self.names = bytes.map { $0.map { $0 | 0x20 } }
            rulesOut = !bytes.contains { $0.isEmpty || $0.contains { $0 >= 0x80 } }
        }

        /// Whether a link target could end in one of the names: false only when it plainly does not (it is all plain characters, and none of the
        /// names is in it, whatever the case), which is nearly every link, so that the key of each is not made.
        func mayName(_ target: String) -> Bool {
            guard rulesOut else { return true }
            var target = target
            return target.withUTF8 { text in
                guard !text.contains(where: { $0 >= 0x80 }) else { return true }
                return names.contains { name in
                    guard name.count <= text.count else { return false }
                    return (0...(text.count - name.count)).contains { start in (0..<name.count).allSatisfy { (text[start + $0] | 0x20) == name[$0] } }
                }
            }
        }
    }

    /// The folders and tags made from all the notes again, and the backlinks brought up to date: a link resolves to the same note as before unless a
    /// note of the name it ends in came, went or moved (`names`), or the note that holds it did (`reset`: its text or its folder changed), so only
    /// those notes' links are taken out of the lists they were in (as `previous`, the index before the change, resolved them) and resolved again;
    /// the rest of the lists are as they were. (Whoever links to a note that moved or went names it, so is among them, and the list under its old id
    /// empties; `moves` and `gone` say which ids the sources had before.)
    private mutating func relist(from previous: WorkspaceIndex, moves: [String: String], gone: Set<String>, names: Set<String>, reset: Set<String>) {
        var tally = WorkspaceIndexer.Tally()
        for note in notes { tally.count(note) }
        listCounts(tally)

        var affected = reset.filter { notesByID[$0] != nil }
        let needles = Needles(names)
        for (source, targets) in links where !affected.contains(source) {
            if targets.contains(where: { needles.mayName($0) && names.contains(Self.linkName(ofKey: Self.linkKey($0))) }) { affected.insert(source) }
        }
        let was = Dictionary(uniqueKeysWithValues: moves.map { ($0.value, $0.key) })
        var result = previous.backlinks
        for source in affected.map({ was[$0] ?? $0 }) + gone {               // out of the lists they were in
            for id in previous.found(by: source) { result[id]?.removeAll { $0 == source }; if result[id]?.isEmpty == true { result[id] = nil } }
        }
        var unsorted = Set<String>()
        for source in affected {                                              // and into the lists they are in now
            for id in found(by: source) { result[id, default: []].append(source); unsorted.insert(id) }
        }
        for id in unsorted { result[id]?.sort { naturalOrder($0, $1) } }
        backlinks = result
    }

    /// The notes that the links of the note resolve to, other than itself.
    private func found(by source: String) -> Set<String> {
        let folder = notesByID[source]?.folder ?? ""
        var found = Set<String>()
        for target in Set(links[source] ?? []) {
            if case .found(let id) = resolveNote(target, from: folder), id != source { found.insert(id) }
        }
        return found
    }
}

nonisolated private extension NoteRecord {
    func moved(to newID: String) -> NoteRecord {
        NoteRecord(id: newID, title: NotePath.title(of: newID), folder: FolderPath.parent(of: newID),
                   modified: modified, created: created, byteCount: byteCount, tags: tags, contentSkipped: contentSkipped, hasConflictingVersions: hasConflictingVersions)
    }

    /// The note once its text is `text` (when it was rewritten): as large as that, and changed now.
    func rewrittenIfNeeded(_ text: String?, at date: Date) -> NoteRecord {
        guard let text else { return self }
        return NoteRecord(id: id, title: title, folder: folder, modified: date, created: created, byteCount: text.utf8.count, tags: tags,
                          contentSkipped: contentSkipped, hasConflictingVersions: hasConflictingVersions)
    }

    func withTags(_ tags: [String]) -> NoteRecord {
        NoteRecord(id: id, title: title, folder: folder, modified: modified, created: created, byteCount: byteCount, tags: tags,
                   contentSkipped: contentSkipped, hasConflictingVersions: hasConflictingVersions)
    }
}
