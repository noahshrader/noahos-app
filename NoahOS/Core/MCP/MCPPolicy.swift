import Foundation

/// The rules of what a connection may touch, from the workspace's `MCPSettings`. Every path a provider names goes through here, as a path
/// and not as text: no `..`, no hidden folder, no way out of a permitted folder by spelling it differently.
nonisolated struct MCPPolicy: Sendable {
    let settings: MCPSettings

    init(_ settings: MCPSettings) { self.settings = settings }

    /// Whether the person left everything open to read, or to add to.
    /// Adding to everything includes reading it, as adding to a chosen folder includes reading that folder.
    var readsEverything: Bool { settings.readAll || settings.writeAll }
    var writesEverything: Bool { settings.writeAll }

    /// With everything not open: folders a provider may read, as the person spelled them: those chosen, and the inbox (what it contributed,
    /// which it must see to avoid contributing twice).
    var readableFolders: [String] { Self.clean(settings.readFolders + settings.writeFolders + [settings.inboxFolder]) }

    /// Folders a provider may add to: those chosen for writing, and the inbox.
    var writableFolders: [String] { Self.clean(settings.writeFolders + [settings.inboxFolder]) }

    /// The inbox, as a folder that can be made.
    var inbox: String { Self.clean([settings.inboxFolder]).first ?? "AI/Inbox" }

    func canRead(noteID id: String) -> Bool {
        if readsEverything { return Self.isNotePath(id) }
        guard let folder = Self.folder(ofNote: id) else { return false }
        return readableFolders.contains { Self.isWithin(folder, folder: $0) }
    }

    func canWrite(noteID id: String) -> Bool {
        if settings.writeAll { return Self.isNotePath(id) }
        guard let folder = Self.folder(ofNote: id) else { return false }
        return writableFolders.contains { Self.isWithin(folder, folder: $0) }
    }

    /// The folder to write in, spelled as the setting spells it, if `requested` is one a provider may write in; nil if not. An empty
    /// `requested` is the inbox. `existing` are the workspace's folders, so that with everything open a different case still names the folder
    /// that is there and does not make a second one.
    func writableFolder(_ requested: String?, existing: [String] = []) -> String? {
        guard let requested, !requested.trimmingCharacters(in: .whitespaces).isEmpty else { return inbox }
        guard let path = Self.validFolder(requested) else { return nil }
        if settings.writeAll { return Self.spelled(path, like: existing) }
        for allowed in writableFolders where Self.isWithin(path, folder: allowed) {
            // Spelled as the person's setting spells it, so a different case cannot make a second folder on a volume that tells them apart.
            let below = path.split(separator: "/").dropFirst(allowed.split(separator: "/").count).map(String.init)
            return ([allowed] + below).joined(separator: "/")
        }
        return nil
    }

    /// Whether `folder` (as the workspace lists it) is one a provider may read.
    func canRead(folder: String) -> Bool {
        if readsEverything { return Self.validFolder(folder) != nil }
        let path = Self.clean([folder]).first ?? ""
        return !path.isEmpty && readableFolders.contains { Self.isWithin(path, folder: $0) }
    }

    // MARK: Paths

    /// `path` as a folder path, or nil if it is not one a provider may name: absolute, with `.` or `..`, a hidden or empty component, or a
    /// character a name cannot have.
    static func validFolder(_ raw: String) -> String? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty }), parts.count <= 12 else { return nil }
        for part in parts where (try? WorkspaceOperations.validName(part)) == nil || part == "." || part == ".." { return nil }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "/")
    }

    /// `path` with its leading folders spelled as the longest of `existing` that matches them spells them.
    static func spelled(_ path: String, like existing: [String]) -> String {
        let parts = path.split(separator: "/").map(String.init)
        for count in stride(from: parts.count, through: 1, by: -1) {
            let prefix = parts.prefix(count).joined(separator: "/")
            if let match = existing.first(where: { PathKey.normalize($0) == PathKey.normalize(prefix) }) {
                return ([match] + parts.dropFirst(count)).joined(separator: "/")
            }
        }
        return path
    }

    /// The settings' folders that are real folder paths, without repeats.
    private static func clean(_ folders: [String]) -> [String] {
        var seen = Set<String>()
        return folders.compactMap { validFolder($0) }.filter { seen.insert(PathKey.normalize($0)).inserted }
    }

    /// A note id's folder, or nil for an id that is not a note path a provider may name (hidden, `..`, not Markdown, or at the workspace's root,
    /// which no setting can permit).
    static func folder(ofNote id: String) -> String? {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, parts.last.map(NotePath.isNote) == true else { return nil }
        guard !parts.contains(where: { $0.isEmpty || $0.hasPrefix(".") }) else { return nil }
        return parts.dropLast().joined(separator: "/")
    }

    /// Whether `id` is a Markdown note path a provider may name, anywhere in the workspace (also at its root): no hidden or empty component.
    static func isNotePath(_ id: String) -> Bool {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.last, NotePath.isNote(last) else { return false }
        return !parts.contains { $0.isEmpty || $0.hasPrefix(".") || $0 == ".." }
    }

    /// Whether `path` is `folder` or inside it, ignoring case and Unicode form, as the file system does.
    static func isWithin(_ path: String, folder: String) -> Bool {
        FolderPath.isWithin(PathKey.normalize(path), folder: PathKey.normalize(folder))
    }
}
