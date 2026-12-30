import Foundation

// Everything in Core is plain Foundation, never writes to the workspace, and is `nonisolated` so it can run
// off the main actor (the app target defaults to MainActor isolation).

nonisolated struct NoteRecord: Identifiable, Hashable, Sendable, Codable {
    let id: String          // path relative to the workspace root, exactly as on disk
    let title: String       // file name without ".md"
    let folder: String      // relative directory, "" for the workspace root
    let modified: Date
    let created: Date
    let byteCount: Int
    let tags: [String]
    let contentSkipped: Bool // iCloud placeholder: not read while indexing so nothing gets downloaded in bulk
    var hasConflictingVersions = false   // iCloud kept another version of it, from a change made on two devices at once (`NoteVersions`)
}

nonisolated struct FolderNode: Identifiable, Hashable, Sendable {
    let id: String          // relative path
    let name: String
    var children: [FolderNode]?   // nil for a leaf, which is what OutlineGroup wants
    var count: Int                // notes in this folder and below
    var ownCount = 0              // notes in this folder itself: what its list shows
}

nonisolated extension FolderNode {
    /// Whether the folder only holds folders: it has some and no note of its own. The Mac's sidebar shows such a folder at the top of the workspace (Projects, Areas, Resources) as a
    /// heading that opens and closes over its folders, not as a folder to choose, so that no note is kept in it and none is hidden by it (a folder with notes of its own is a row).
    var isGroup: Bool { children?.isEmpty == false && ownCount == 0 }

    /// This folder and everything below it, at `path`.
    func relocated(to path: String) -> FolderNode {
        FolderNode(id: path, name: name, children: children?.map { $0.relocated(to: FolderPath.join(path, $0.name)) }, count: count, ownCount: ownCount)
    }
}

nonisolated extension Array where Element == FolderNode {
    /// The path of every folder here and below them.
    var paths: [String] { flatMap { [$0.id] + ($0.children ?? []).paths } }

    /// The folders directly in `path` (`""` for the top level), in the order they are in here.
    func folders(in path: String) -> [FolderNode] {
        if path.isEmpty { return self }
        guard let ancestor = first(where: { FolderPath.isWithin(path, folder: $0.id) }) else { return [] }
        return ancestor.id == path ? ancestor.children ?? [] : (ancestor.children ?? []).folders(in: path)
    }

    /// The tree with `folder` shown under `name`, as it will be called once it is renamed: used to show a rename at once, before the disk and
    /// the index have caught up. It keeps its path until then, and so its place, its selection and whether it is open.
    func naming(_ folder: String, _ name: String) -> [FolderNode] {
        map { node in
            if node.id == folder { return FolderNode(id: node.id, name: name, children: node.children, count: node.count, ownCount: node.ownCount) }
            guard FolderPath.isWithin(folder, folder: node.id) else { return node }
            var n = node
            n.children = n.children?.naming(folder, name)
            return n
        }
    }

    /// The tree as it will be once `folder` has moved into `parent` (`""` is the top level): used to show a move at once,
    /// before the disk and the index have caught up. Note counts follow, and the folder keeps the identity it will have.
    func moving(_ folder: String, into parent: String) -> [FolderNode] {
        func find(_ nodes: [FolderNode]) -> FolderNode? {
            for node in nodes { if node.id == folder { return node }; if let found = node.children.flatMap(find) { return found } }
            return nil
        }
        guard let node = find(self) else { return self }
        guard FolderPath.canMove(folder, into: parent) else { return self }   // not a move, or into itself
        let newPath = FolderPath.join(parent, node.name)
        let moved = node.relocated(to: newPath)
        func rebuild(_ nodes: [FolderNode], level: String) -> [FolderNode] {
            var result: [FolderNode] = nodes.compactMap { original in
                guard original.id != folder else { return nil }
                var n = original
                if FolderPath.isWithin(folder, folder: n.id) { n.count -= moved.count }   // an ancestor loses the notes (`folder` itself was dropped above)
                if FolderPath.isWithin(parent, folder: n.id) { n.count += moved.count }                  // the new parent and its ancestors gain them
                let kids = rebuild(n.children ?? [], level: n.id)
                n.children = kids.isEmpty ? nil : kids
                return n.count > 0 ? n : nil
            }
            if level == parent { result.append(moved) }
            return result
        }
        return rebuild(self, level: "")
    }
}

/// A folder a folder can be moved into, as a menu offers it: with the folders in it that it can be moved into, or that have one in them.
nonisolated struct MoveDestination: Identifiable, Equatable, Sendable {
    let path: String
    let name: String
    /// The folder can be put straight in this one (it is not there already). When not, this is here only for what is in it.
    let isAllowed: Bool
    let children: [MoveDestination]
    var id: String { path }
}

nonisolated extension Array where Element == FolderNode {
    /// Where the folder `folder` can be moved to: whether the top level is one, and the folders that are (or hold one), in the order they are in
    /// here. Not `folder` itself or anything in it, and not where it already is (`FolderPath.canMove`), and nothing is moved into the inbox.
    func destinations(forMoving folder: String, inbox: InboxSettings) -> (topLevel: Bool, folders: [MoveDestination]) {
        destinations(excluding: folder) { FolderPath.canMove(folder, into: $0) && inbox.allowsAdding(to: $0) }
    }

    /// Where a note in `folder` can be moved to: every folder but that one and the inbox. Never the top level: notes are kept in folders.
    func destinations(forMovingNoteIn folder: String, inbox: InboxSettings) -> (topLevel: Bool, folders: [MoveDestination]) {
        destinations(excluding: nil) { $0 != folder && !$0.isEmpty && inbox.allowsAdding(to: $0) }
    }

    private func destinations(excluding folder: String?, allowing allowed: (String) -> Bool) -> (topLevel: Bool, folders: [MoveDestination]) {
        func places(_ nodes: [FolderNode]) -> [MoveDestination] {
            nodes.compactMap { node in
                if let folder, FolderPath.isWithin(node.id, folder: folder) { return nil }
                let inside = places(node.children ?? [])
                let isAllowed = allowed(node.id)
                return isAllowed || !inside.isEmpty ? MoveDestination(path: node.id, name: node.name, isAllowed: isAllowed, children: inside) : nil
            }
        }
        return (allowed(""), places(self))
    }
}

nonisolated struct TagCount: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let count: Int
}

nonisolated extension WorkspaceIndex {
    /// Lists a note: in the index by its id, its path and its name, and in the counts of its folders and tags.
    fileprivate mutating func add(_ record: NoteRecord, to tally: inout WorkspaceIndexer.Tally) {
        notes.append(record)
        list(record)
        tally.count(record)
    }

    /// Puts a note in the maps that find it: by its id, its path, its name and its title as searched.
    mutating func list(_ record: NoteRecord) {
        notesByID[record.id] = record
        foldedTitles[record.id] = Array(NoteSearch.fold(record.title).utf8)
        noteIDsByPathKey[PathKey.normalize(NotePath.withoutSuffix(record.id))] = record.id
        noteIDsByName[PathKey.normalize(record.title), default: []].append(record.id)
    }

    /// Takes a note out of those maps. What was read of it (`read`) is not touched.
    mutating func unlist(_ record: NoteRecord) {
        notesByID[record.id] = nil
        foldedTitles[record.id] = nil
        noteIDsByPathKey[PathKey.normalize(NotePath.withoutSuffix(record.id))] = nil
        noteIDsByName[PathKey.normalize(record.title), default: []].removeAll { $0 == record.id }
    }

    /// Reads a note's text into the index (what it links to, its pictures, the text to search) and returns its tags.
    mutating func read(_ text: String, ofNote id: String) -> [String] {
        let wikiLinks = WikiLinkFinder.find(in: text)
        links[id] = wikiLinks.map(\.target)
        imageRefs[id] = EmbedFinder.images(in: text, wikiLinks: wikiLinks)
        texts[id] = text
        foldedTexts[id] = Array(NoteSearch.fold(text).utf8)
        return TagParser.tags(in: text)
    }

    /// Once every note is added: what is made from all of them.
    fileprivate mutating func finishListing(_ tally: WorkspaceIndexer.Tally) {
        backlinks = WorkspaceIndexer.backlinks(in: self)
        listCounts(tally)
    }

    /// The folder tree and the tags, from the counts of the notes.
    mutating func listCounts(_ tally: WorkspaceIndexer.Tally) {
        folders = WorkspaceIndexer.folderTree(counts: tally.folders, ownCounts: tally.ownFolders)
        tags = tally.tags.map { TagCount(name: $0.key, count: $0.value) }.sorted { naturalOrder($0.name, $1.name) }
    }
}

nonisolated extension WorkspaceIndex {
    /// This index with the conflict flags `WorkspaceIndexer.conflictFlags` found, or nil if they change nothing. A note the index no longer has is skipped.
    func applying(conflictFlags flags: [String: Bool]) -> WorkspaceIndex? {
        let changed = flags.filter { id, flag in notesByID[id].map { $0.hasConflictingVersions != flag } ?? false }
        guard !changed.isEmpty else { return nil }
        var index = self
        for (id, flag) in changed { index.notesByID[id]?.hasConflictingVersions = flag }
        index.notes = notes.map { note in
            guard let flag = changed[note.id] else { return note }
            var note = note
            note.hasConflictingVersions = flag
            return note
        }
        return index
    }
}

nonisolated struct WorkspaceIndex: Sendable {
    var notes: [NoteRecord] = []
    var notesByID: [String: NoteRecord] = [:]
    var folders: [FolderNode] = []
    var tags: [TagCount] = []
    /// normalized relative path -> actual relative path, for every non-Markdown file
    var attachmentPaths: [String: String] = [:]
    /// normalized file name -> actual relative paths
    var attachmentsByName: [String: [String]] = [:]
    /// lowercased extensions of every non-Markdown file in the workspace (used to tell `![[photo.png]]` from `![[Plan v1.2]]`)
    var attachmentExtensions: Set<String> = []
    /// note id -> targets of the wiki links in it, as written (notes and attachments alike; resolution tells them apart)
    var links: [String: [String]] = [:]
    /// note id -> its first few picture embeds, as written (`thumbnailAttachment(for:)` picks the one that exists)
    var imageRefs: [String: [EmbedRef]] = [:]
    /// note id -> the picture its thumbnail showed when the workspace was last scanned, for an index made from a `WorkspaceSnapshot`, which
    /// has no embeds to look in. A scan does not set it.
    var keptThumbnails: [String: String] = [:]
    /// note id -> the note's source text (for snippets) and the same text folded for matching (see `NoteSearch.fold`).
    /// Notes that are iCloud placeholders have neither.
    var texts: [String: String] = [:]
    var foldedTexts: [String: [UInt8]] = [:]
    /// Titles in the same folded form, so a query does not fold every title again.
    var foldedTitles: [String: [UInt8]] = [:]
    /// note id -> ids of the notes that link to it
    var backlinks: [String: [String]] = [:]
    /// normalized path without ".md" -> id, and normalized file name without ".md" -> ids (for link resolution)
    var noteIDsByPathKey: [String: String] = [:]
    var noteIDsByName: [String: [String]] = [:]
    var skippedContentCount = 0
    var indexSeconds: Double = 0

    static let empty = WorkspaceIndex()
}

extension WorkspaceIndex {
    /// Whether `other` shows the workspace exactly as this does: the same notes, folders, tags, files, texts, links and pictures. Not how long it took to make. The
    /// rest of an index (the backlinks, the folded texts, the lookup tables) is made from these, so it is the same when they are.
    func hasSameContent(as other: WorkspaceIndex) -> Bool {
        notes.count == other.notes.count && skippedContentCount == other.skippedContentCount && notes == other.notes && folders == other.folders && tags == other.tags
            && attachmentPaths == other.attachmentPaths && links == other.links && imageRefs == other.imageRefs && keptThumbnails == other.keptThumbnails && texts == other.texts
    }

    /// The notes whose path has every word of `query` (case aside), in the workspace's order, the first `limit`: what a picker of a note offers as it is typed in.
    func notes(withPathContaining query: String, limit: Int = 40) -> [NoteRecord] {
        let words = query.split(separator: " ")
        return Array(notes.lazy.filter { note in words.allSatisfy { note.id.localizedCaseInsensitiveContains($0) } }.prefix(limit))
    }
}

/// The one ordering used for folder names, tags and titles: Finder-style natural order ("Note 2" before "Note 10").
nonisolated func naturalOrder(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }

nonisolated enum PathKey {
    /// Case-insensitive, Unicode-normalized key. File names on disk can be decomposed (NFD) while links are typed composed (NFC).
    static func normalize(_ s: String) -> String {
        // ASCII is its own canonical form: skipping the Foundation round trip is what makes resolving every link of a workspace cheap
        s.utf8.allSatisfy { $0 < 0x80 } ? s.lowercased() : s.precomposedStringWithCanonicalMapping.lowercased()
    }
}

nonisolated enum WorkspaceIndexer {
    /// Whether a change at this path (its components below the workspace root) concerns the index: nothing inside a dot-folder
    /// (`.obsidian`, `.git`, `.trash`, `.noahos`), no dot-file (`.DS_Store`), except an iCloud stub, which stands for the file it replaces.
    /// The scan below applies the same rule name by name.
    static func isListed(_ components: [String]) -> Bool {
        guard let last = components.last else { return true }
        if components.dropLast().contains(where: { $0.hasPrefix(".") }) { return false }
        return !last.hasPrefix(".") || ICloudFile.realName(ofStub: last) != nil
    }

    /// The scan on a background thread: cancelling the calling task cancels the walk, and the partial result is then discarded
    /// by the caller (check `Task.isCancelled` after awaiting).
    static func scan(root: URL, previous: WorkspaceIndex? = nil, conflicts: ConflictCheck = .all, priority: TaskPriority = .userInitiated) async -> WorkspaceIndex {
        let walk = Task.detached(priority: priority) { build(root: root, previous: previous, conflicts: conflicts, isCancelled: { Task.isCancelled }) }
        return await withTaskCancellationHandler { await walk.value } onCancel: { walk.cancel() }
    }

    /// Whether a scan asks iCloud if each note has conflicting versions. That is the one expensive thing a scan does (about 0.8 ms a note,
    /// where everything else it reads about a note takes 0.02 ms): with 1,500 notes it is the whole of a scan whose notes have not changed.
    enum ConflictCheck: Sendable {
        /// Every note, every scan.
        case all
        /// Only the notes that are new or have changed since `previous`; the rest keep the flag `previous` has. `conflictFlags` checks them all.
        case changedOnly
    }

    /// Read-only scan. Skips dot-directories and dot-files. `previous` lets unchanged notes (same size and modified date)
    /// reuse their tags instead of being read again. If `isCancelled` turns true the partial result must be discarded.
    static func build(root: URL, previous: WorkspaceIndex? = nil, conflicts: ConflictCheck = .all, isCancelled: () -> Bool = { false }) -> WorkspaceIndex {
        let start = Date()
        var index = WorkspaceIndex()
        var tally = Tally()

        // `enumerator(atPath:)` yields paths relative to the root exactly as stored on disk, so no prefix arithmetic on URLs
        // (which breaks when the root is reached through a symlink such as /var -> /private/var).
        guard let walker = FileManager.default.enumerator(atPath: root.path) else { return index }
        while let found = walker.nextObject() as? String {
            if isCancelled() { return index }
            var rel = found
            var name = FolderPath.name(of: rel)
            // A file that is not on this device may be listed as a hidden stub, ".Note.md.icloud": it is still the file "Note.md".
            var isStub = false
            if name.hasPrefix("."), let real = ICloudFile.realName(ofStub: name), !real.hasPrefix(".") {
                rel = FolderPath.join(FolderPath.parent(of: rel), real)
                name = real
                isStub = true
                if FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path) { continue }   // downloaded since: listed under its own name
            } else if name.hasPrefix(".") {      // .obsidian, .git, .trash, .DS_Store
                if walker.fileAttributes?[.type] as? FileAttributeType == .typeDirectory { walker.skipDescendants() }      // on a file it would skip the rest of its folder
                continue
            }
            let url = root.appendingPathComponent(rel)
            let onDisk = isStub ? root.appendingPathComponent(found) : url      // what is there: the file, or its stub
            guard let values = try? onDisk.resourceValues(forKeys: fileKeys), values.isRegularFile == true else { continue }
            if NotePath.isNote(name) {
                let facts = FileFacts(values, isStub: isStub, url: url)
                var tags: [String] = []
                let old = previous?.notesByID[rel].flatMap { facts.matches($0) ? $0 : nil }   // the note as it was, if the file is the same
                let hasConflicts: Bool
                if conflicts == .changedOnly, let old { hasConflicts = old.hasConflictingVersions }
                else { hasConflicts = hasConflictingVersions(onDisk) }
                if let old, !old.contentSkipped, previous?.texts[rel] != nil {          // a note whose first read failed is read again
                    tags = old.tags
                    index.links[rel] = previous?.links[rel]
                    index.imageRefs[rel] = previous?.imageRefs[rel]
                    index.texts[rel] = previous?.texts[rel]
                    index.foldedTexts[rel] = previous?.foldedTexts[rel]
                } else if !facts.skipped, let data = try? Data(contentsOf: url) {
                    let text = String(decoding: data, as: UTF8.self)
                    tags = index.read(text, ofNote: rel)
                }
                if facts.skipped { index.skippedContentCount += 1 }
                index.add(facts.record(id: rel, tags: tags, hasConflicts: hasConflicts), to: &tally)
            } else {
                index.attachmentPaths[PathKey.normalize(rel)] = rel
                index.attachmentsByName[PathKey.normalize(name), default: []].append(rel)
                index.attachmentExtensions.insert(url.pathExtension.lowercased())
            }
        }
        index.finishListing(tally)
        index.indexSeconds = Date().timeIntervalSince(start)
        return index
    }

    private static let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]

    /// What a note's file says of itself without reading it: when it changed and how large it is, and whether its text is not on this device
    /// (an iCloud stub, or a file not downloaded), in which case it is listed without being read.
    private struct FileFacts {
        let modified: Date, created: Date, byteCount: Int, skipped: Bool

        init(_ values: URLResourceValues, isStub: Bool, url: URL) {
            skipped = isStub || ICloudFile.isDataless(url)
            modified = values.contentModificationDate ?? .distantPast
            created = values.creationDate ?? modified
            byteCount = isStub ? 0 : (values.fileSize ?? 0)       // a stub's own size says nothing about the note
        }

        /// Whether the note is the file as it is: the same size, changed when it last was, and on this device or not as it is now.
        func matches(_ note: NoteRecord) -> Bool { note.modified == modified && note.byteCount == byteCount && note.contentSkipped == skipped }

        func record(id: String, tags: [String], hasConflicts: Bool) -> NoteRecord {
            NoteRecord(id: id, title: NotePath.title(of: id), folder: FolderPath.parent(of: id), modified: modified, created: created, byteCount: byteCount,
                       tags: tags, contentSkipped: skipped, hasConflictingVersions: hasConflicts)
        }
    }

    /// A note as its file is now, read alone (a scan reads them all).
    struct NoteOnDisk: Sendable {
        var record: NoteRecord
        /// Its text, nil when it is not on this device.
        var text: String?
    }

    enum NoteReading: Sendable {
        /// There is no such file.
        case absent
        /// It is the file the index has: same size, changed when it last was.
        case unchanged
        case changed(NoteOnDisk)
    }

    /// Reads the note `id` alone, unless it is the file `known` describes. Never coordinated, as the scan does not.
    static func readNote(_ id: String, root: URL, known: NoteRecord?) -> NoteReading {
        let url = root.appendingPathComponent(id)
        let stub = url.deletingLastPathComponent().appendingPathComponent(ICloudFile.stubName(for: url.lastPathComponent))
        let isStub = !FileManager.default.fileExists(atPath: url.path)
        guard let values = try? (isStub ? stub : url).resourceValues(forKeys: fileKeys), values.isRegularFile == true else { return .absent }
        let facts = FileFacts(values, isStub: isStub, url: url)
        if let known, facts.matches(known) { return .unchanged }
        let text = facts.skipped ? nil : (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
        return .changed(NoteOnDisk(record: facts.record(id: id, tags: [], hasConflicts: hasConflictingVersions(isStub ? stub : url)), text: text))
    }

    /// Whether iCloud holds another version of the file that it could not choose between (a change made on two devices at once).
    private static func hasConflictingVersions(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey]))?.ubiquitousItemHasUnresolvedConflicts ?? false
    }

    /// Whether each of `notes` has conflicting versions now, by id: what a scan that checks `.changedOnly` leaves to be asked, off the main
    /// thread and without hurry (`WorkspaceIndex.applying(conflictFlags:)` puts it in the index). Cancelling the calling task cancels it.
    static func conflictFlags(root: URL, notes: [NoteRecord], priority: TaskPriority = .utility) async -> [String: Bool] {
        let check = Task.detached(priority: priority) { () -> [String: Bool] in
            var flags: [String: Bool] = [:]
            for note in notes {
                if Task.isCancelled { return flags }
                let file = root.appendingPathComponent(note.id)
                let url = FileManager.default.fileExists(atPath: file.path) ? file : file.deletingLastPathComponent().appendingPathComponent(ICloudFile.stubName(for: file.lastPathComponent))
                flags[note.id] = hasConflictingVersions(url)
            }
            return flags
        }
        return await withTaskCancellationHandler { await check.value } onCancel: { check.cancel() }
    }

    /// The index of notes known only by their records: what the lists show (the notes, the folders with their counts, the tags), and
    /// nothing read from the notes' text. For showing a workspace's last state at once, until a scan has read it again (`WorkspaceSnapshot`).
    static func listing(of notes: [NoteRecord], thumbnails: [String: String] = [:]) -> WorkspaceIndex {
        var index = WorkspaceIndex(), tally = Tally()
        index.keptThumbnails = thumbnails
        for note in notes { index.add(note, to: &tally) }
        index.finishListing(tally)
        return index
    }

    /// The counts a listing is made of, as notes are added to it.
    struct Tally {
        var ownFolders: [String: Int] = [:], tags: [String: Int] = [:]

        /// Counts a note in the folder it is directly in, and its tags.
        mutating func count(_ record: NoteRecord) {
            if !record.folder.isEmpty { ownFolders[record.folder, default: 0] += 1 }
            for tag in record.tags { tags[tag, default: 0] += 1 }
        }

        /// The notes in each folder, with those in the folders below it: every folder a note is in counts it.
        var folders: [String: Int] {
            var counts: [String: Int] = [:]
            for (folder, count) in ownFolders {
                var path = ""
                for dir in folder.split(separator: "/") { path = path.isEmpty ? String(dir) : path + "/" + dir; counts[path, default: 0] += count }
            }
            return counts
        }
    }

    /// Who links to whom, from the links each note holds. A note's own links to itself do not count.
    static func backlinks(in index: WorkspaceIndex) -> [String: [String]] {
        var result: [String: Set<String>] = [:]
        for (source, targets) in index.links {
            let folder = index.notesByID[source]?.folder ?? ""
            for target in Set(targets) {
                if case .found(let id) = index.resolveNote(target, from: folder), id != source { result[id, default: []].insert(source) }
            }
        }
        return result.mapValues { $0.sorted { naturalOrder($0, $1) } }
    }

    /// Folder tree from per-folder recursive note counts (`ownCounts` are the notes in the folder itself). Folders with no notes
    /// below them do not appear.
    static func folderTree(counts: [String: Int], ownCounts: [String: Int] = [:]) -> [FolderNode] {
        var childrenOf: [String: [String]] = [:]
        for path in counts.keys {
            let parent = path.contains("/") ? String(path[..<path.lastIndex(of: "/")!]) : ""
            childrenOf[parent, default: []].append(path)
        }
        func node(_ path: String) -> FolderNode {
            let kids = (childrenOf[path] ?? []).map(node).sorted { naturalOrder($0.name, $1.name) }
            return FolderNode(id: path, name: path.split(separator: "/").last.map(String.init) ?? path,
                              children: kids.isEmpty ? nil : kids, count: counts[path] ?? 0, ownCount: ownCounts[path] ?? 0)
        }
        return (childrenOf[""] ?? []).map(node).sorted { naturalOrder($0.name, $1.name) }
    }
}
