import Foundation

nonisolated enum OperationError: Error, LocalizedError, Equatable, Sendable {
    case invalidName(String)
    case alreadyExists(String)
    case notFound(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .invalidName(let why): why
        case .alreadyExists(let name): "“\(name)” already exists in that folder."
        case .notFound(let name): "“\(name)” is no longer there."
        case .failed(let why): why
        }
    }
}

/// The only code that creates, renames or deletes files in the workspace. Every operation refuses to overwrite anything and
/// reports what it did. Renaming and trashing existing files go through file coordination (so iCloud and other
/// coordinated writers see them); creating a new file cannot collide with anyone's edits.
nonisolated enum WorkspaceOperations {
    /// A name fit for a file or folder: trimmed, no path separators, not hidden, not empty.
    static func validName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { throw OperationError.invalidName("A name can’t be empty.") }
        if name.contains("/") || name.contains(":") { throw OperationError.invalidName("A name can’t contain “/” or “:”.") }
        if name.hasPrefix(".") { throw OperationError.invalidName("A name can’t start with a period.") }
        if name.utf8.count > 200 { throw OperationError.invalidName("That name is too long.") }
        return name
    }

    /// A note's name: as `validName`, without a `.md` the person typed (the file gets it once).
    static func validNoteName(_ raw: String) throws -> String {
        let name = try validName(raw)
        return NotePath.isNote(name) ? try validName(NotePath.withoutSuffix(name)) : name
    }

    /// The id a new note titled `title` in `folder` would get now (“Name”, or “Name 2”, “Name 3”… where that is taken), nothing made. It is what
    /// `createNote` returns unless another writer takes the name first, which `create(noteWithID:)` then refuses.
    static func availableNoteID(titled title: String, inFolder folder: String, root: URL) throws -> String {
        let name = try validNoteName(title)
        for n in 1...200 {
            let id = NotePath.id(folder: folder, title: n == 1 ? name : "\(name) \(n)")
            if !FileManager.default.fileExists(atPath: root.appendingPathComponent(id).path) { return id }
        }
        throw OperationError.alreadyExists(name)
    }

    /// Makes the note `id` (from `availableNoteID`) with `contents`, and the folder it is in if need be. Nothing is overwritten: a name taken
    /// since is an error.
    static func create(noteWithID id: String, root: URL, contents: Data = Data()) throws {
        let url = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try contents.write(to: url, options: .withoutOverwriting) }
        catch let e as CocoaError where e.code == .fileWriteFileExists { throw OperationError.alreadyExists(NotePath.title(of: id)) }
        catch { throw OperationError.failed("The note could not be created: \(error.localizedDescription)") }
    }

    /// A new, empty-by-default note in `folder`. A name that is taken becomes “Name 2”, “Name 3”… (or, with `uniquely`
    /// off, is an error, for notes that must have exactly that name); nothing is overwritten.
    static func createNote(titled title: String, inFolder folder: String, root: URL, contents: Data = Data(), uniquely: Bool = true) throws -> String {
        let name = try validNoteName(title)
        let dir = folder.isEmpty ? root : root.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for n in 1...(uniquely ? 200 : 1) {
            let file = n == 1 ? "\(name).md" : "\(name) \(n).md"
            do {
                try contents.write(to: dir.appendingPathComponent(file), options: .withoutOverwriting)
                return folder.isEmpty ? file : folder + "/" + file
            } catch let e as CocoaError where e.code == .fileWriteFileExists { continue }
            catch { throw OperationError.failed("The note could not be created: \(error.localizedDescription)") }
        }
        throw OperationError.alreadyExists(name)
    }

    /// Where a workspace keeps the files its notes embed.
    static let attachmentFolder = "_attachments"

    /// Copies a file into the workspace's attachments folder (made if need be) and returns its path there. Nothing is overwritten:
    /// a name that is taken becomes “name 2.ext”, “name 3.ext”… unless the file there is this very file, which is used as it
    /// is, so the same picture dropped twice is kept once. The name is made fit to write in a `[[link]]`. The copy is
    /// coordinated, so a file that is still in iCloud is downloaded first.
    static func importAttachment(from source: URL, root: URL) throws -> String {
        let folder = root.appendingPathComponent(attachmentFolder)
        let ext = source.pathExtension
        let stem = linkSafe(source.deletingPathExtension().lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for n in 1...200 {
                let name = (n == 1 ? stem : "\(stem) \(n)") + (ext.isEmpty ? "" : "." + ext)
                let target = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: target.path) {
                    if FileManager.default.contentsEqual(atPath: source.path, andPath: target.path) { return attachmentFolder + "/" + name }
                    continue
                }
                var failure: Error?
                var coordination: NSError?
                NSFileCoordinator().coordinate(readingItemAt: source, options: [], writingItemAt: target, options: .forReplacing, error: &coordination) { read, write in
                    do { try FileManager.default.copyItem(at: read, to: write) } catch { failure = error }
                }
                if let error = failure ?? coordination { throw error }
                return attachmentFolder + "/" + name
            }
        } catch { throw OperationError.failed("“\(source.lastPathComponent)” could not be added: \(error.localizedDescription)") }
        throw OperationError.alreadyExists(source.lastPathComponent)
    }

    /// A file name without what would break a `[[link]]` to it (`[ ] | # ^`) or a path (`/ \ :`).
    private static func linkSafe(_ name: String) -> String {
        let cleaned = String(name.map { "[]|#^/\\:".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty || cleaned.hasPrefix(".") ? "Attachment" + cleaned : cleaned
    }

    /// A new folder. An empty folder does not show in the index (folders appear once they hold a note), so the
    /// caller opens a first note in it.
    static func createFolder(named raw: String, inFolder parent: String, root: URL) throws -> String {
        let name = try validName(raw)
        let path = parent.isEmpty ? name : parent + "/" + name
        let url = root.appendingPathComponent(path)
        if FileManager.default.fileExists(atPath: url.path) { throw OperationError.alreadyExists(name) }
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
        catch { throw OperationError.failed("The folder could not be created: \(error.localizedDescription)") }
        return path
    }

    /// Moves a note to the Trash, where it can be put back from.
    static func trash(_ id: String, root: URL) throws {
        try moveToTrash(id, root: root, isFolder: false)
    }

    /// Moves files of the workspace (attachments) to the Trash, where they can be put back from. One that is gone, or cannot be moved, is left: the paths of those are returned.
    static func trashFiles(_ paths: [String], root: URL) -> [String] {
        paths.filter { (try? moveToTrash($0, root: root, isFolder: false)) == nil }
    }

    /// Deletes a note that was made and never written in (`WorkspaceCore.blankNotes`), for good: a file with nothing in it is not worth a place in the Trash. A note that
    /// has anything in it, or is no longer there, is left as it is.
    static func discardEmpty(_ id: String, root: URL) throws {
        let url = root.appendingPathComponent(id)
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == 0 else { return }
        var coordError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { u in
            do { try FileManager.default.removeItem(at: u) } catch { failure = error }
        }
        if let error = coordError ?? failure { throw OperationError.failed("The note could not be deleted: \(error.localizedDescription)") }
    }

    /// Moves a folder, with everything in it, to the Trash, where it can be put back from. Never the workspace itself.
    static func trashFolder(_ path: String, root: URL) throws {
        guard !path.isEmpty else { throw OperationError.failed("The workspace itself cannot be moved to the Trash.") }
        try moveToTrash(path, root: root, isFolder: true)
    }

    private static func moveToTrash(_ path: String, root: URL, isFolder: Bool) throws {
        let url = root.appendingPathComponent(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue == isFolder else {
            throw OperationError.notFound(FolderPath.name(of: path))
        }
        var coordError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { u in
            do { try FileManager.default.trashItem(at: u, resultingItemURL: nil) } catch { failure = error }
        }
        if let error = coordError ?? failure { throw OperationError.failed("The \(isFolder ? "folder" : "note") could not be moved to the Trash: \(error.localizedDescription)") }
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let x = try? a.resourceValues(forKeys: key).fileResourceIdentifier,
              let y = try? b.resourceValues(forKeys: key).fileResourceIdentifier else { return false }
        return x.isEqual(y)
    }

    /// What renaming a note takes, checked and not done: its new id, and whether the new name is the note's own under another spelling (only the
    /// case differs), which a file system that ignores case refuses to move directly. Throws what `rename` would, so that a rename can be shown
    /// at once and still be known to be allowed.
    private static func renamePlan(_ id: String, to newTitle: String, root: URL) throws -> (newID: String, sameFile: Bool) {
        let title = try validNoteName(newTitle)
        let newID = NotePath.id(folder: FolderPath.parent(of: id), title: title)
        if newID == id { return (id, false) }
        let from = root.appendingPathComponent(id), to = root.appendingPathComponent(newID)
        guard FileManager.default.fileExists(atPath: from.path) else { throw OperationError.notFound(FolderPath.name(of: id)) }
        // a name that already exists is refused, unless it is this very file under another spelling (only the case changed)
        let taken = FileManager.default.fileExists(atPath: to.path)
        let sameFile = taken && isSameFile(from, to)
        if taken && !sameFile { throw OperationError.alreadyExists(title) }
        return (newID, sameFile)
    }

    /// The id a note will have once renamed to `newTitle`: the name is checked and the file is known to be there and the new name free.
    static func renamedID(_ id: String, to newTitle: String, root: URL) throws -> String { try renamePlan(id, to: newTitle, root: root).newID }

    /// Renames a note's file within its folder and returns its new id. Only the file is renamed; see `NoteRenamer`
    /// for what else has to follow.
    static func rename(_ id: String, to newTitle: String, root: URL) throws -> String {
        let (newID, sameFile) = try renamePlan(id, to: newTitle, root: root)
        if newID == id { return id }
        do { try coordinatedMove(from: root.appendingPathComponent(id), to: root.appendingPathComponent(newID), viaTemporaryName: sameFile) }
        catch { throw OperationError.failed("The note could not be renamed: \(error.localizedDescription)") }
        return newID
    }

    /// Moves a note's file into `folder` and returns its new id. Refuses the top of the workspace (notes are kept in folders) and to replace a note
    /// of the same name; see `NoteRenamer` for what else has to follow.
    static func moveNote(_ id: String, into folder: String, root: URL) throws -> String {
        if folder.isEmpty { throw OperationError.invalidName("A note can’t be moved to the top level of the workspace.") }
        return try move(id, into: folder, root: root)
    }

    /// What moving a note into `folder` takes, checked and not done: its new id. Throws what `moveNote` would.
    private static func movePlan(_ id: String, into folder: String, root: URL) throws -> String {
        let name = FolderPath.name(of: id)
        let newID = FolderPath.join(folder, name)
        if newID == id { return id }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(id).path) else { throw OperationError.notFound(name) }
        guard folder.isEmpty || isFolder(root.appendingPathComponent(folder)) else { throw OperationError.notFound(FolderPath.name(of: folder)) }
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(newID).path) { throw OperationError.alreadyExists(name) }
        return newID
    }

    /// The id a note will have once moved into `folder`, as `rename`'s `renamedID`: refused where `moveNote` is.
    static func movedID(_ id: String, into folder: String, root: URL) throws -> String {
        if folder.isEmpty { throw OperationError.invalidName("A note can’t be moved to the top level of the workspace.") }
        return try movePlan(id, into: folder, root: root)
    }

    private static func move(_ id: String, into folder: String, root: URL) throws -> String {
        let newID = try movePlan(id, into: folder, root: root)
        if newID == id { return id }
        do { try coordinatedMove(from: root.appendingPathComponent(id), to: root.appendingPathComponent(newID)) }
        catch { throw OperationError.failed("The note could not be moved: \(error.localizedDescription)") }
        return newID
    }

    /// Moves a file or folder the way the file system and iCloud expect: coordinated, and announced to file presenters.
    /// `viaTemporaryName`: `to` is `from` under another spelling (only the case differs), which a file system that ignores
    /// case refuses to move directly, so it goes through a hidden name.
    private static func coordinatedMove(from: URL, to: URL, viaTemporaryName: Bool = false) throws {
        var coordError: NSError?
        var failure: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to, options: .forReplacing, error: &coordError) { src, dst in
            do {
                if viaTemporaryName {
                    let temp = src.deletingLastPathComponent().appendingPathComponent(".rename-\(UUID().uuidString)")
                    try FileManager.default.moveItem(at: src, to: temp)
                    do { try FileManager.default.moveItem(at: temp, to: dst) }
                    catch { try? FileManager.default.moveItem(at: temp, to: src); throw error }   // never leave it under the hidden name
                } else {
                    try FileManager.default.moveItem(at: src, to: dst)
                }
                coordinator.item(at: src, willMoveTo: dst)
                coordinator.item(at: src, didMoveTo: dst)
            } catch { failure = error }
        }
        if let error = coordError ?? failure { throw error }
    }

    /// Removes the folder if nothing is in it (a `.DS_Store` does not count), and says whether it did. A folder with anything in it is left.
    @discardableResult
    static func removeFolderIfEmpty(_ folder: String, root: URL) -> Bool {
        let url = root.appendingPathComponent(folder)
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: url.path), contents.allSatisfy({ $0 == ".DS_Store" }) else { return false }
        var coordError: NSError?
        var removed = false
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { target in
            removed = (try? FileManager.default.removeItem(at: target)) != nil
        }
        return removed
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Moves a folder, with everything in it, into `parent` (`""` is the top of the workspace) and returns its new path. Refuses
    /// to move a folder into itself or its own subfolders, and to replace a folder or note of the same name.
    static func moveFolder(_ folder: String, into parent: String, root: URL) throws -> String {
        let name = FolderPath.name(of: folder)
        let newPath = FolderPath.join(parent, name)
        if newPath == folder { return folder }
        if FolderPath.isWithin(parent, folder: folder) { throw OperationError.invalidName("A folder can’t be moved into itself.") }
        let from = root.appendingPathComponent(folder), to = root.appendingPathComponent(newPath)
        guard isFolder(from) else { throw OperationError.notFound(name) }
        guard parent.isEmpty || isFolder(root.appendingPathComponent(parent)) else { throw OperationError.notFound(FolderPath.name(of: parent)) }
        if FileManager.default.fileExists(atPath: to.path) { throw OperationError.alreadyExists(name) }
        do { try coordinatedMove(from: from, to: to) }
        catch { throw OperationError.failed("The folder could not be moved: \(error.localizedDescription)") }
        return newPath
    }

    /// Renames a folder within the folder it is in, with everything in it, and returns its new path. Refuses to replace another folder
    /// or note, unless it is this very folder under another spelling (only the case changed). See `FolderMover` for what else has to follow.
    static func renameFolder(_ folder: String, to newName: String, root: URL) throws -> String {
        let name = try validName(newName)
        let newPath = FolderPath.join(FolderPath.parent(of: folder), name)
        if newPath == folder { return folder }
        let from = root.appendingPathComponent(folder), to = root.appendingPathComponent(newPath)
        guard isFolder(from) else { throw OperationError.notFound(FolderPath.name(of: folder)) }
        let taken = FileManager.default.fileExists(atPath: to.path)
        let sameFolder = taken && isSameFile(from, to)
        if taken && !sameFolder { throw OperationError.alreadyExists(name) }
        do { try coordinatedMove(from: from, to: to, viaTemporaryName: sameFolder) }
        catch { throw OperationError.failed("The folder could not be renamed: \(error.localizedDescription)") }
        return newPath
    }
}
