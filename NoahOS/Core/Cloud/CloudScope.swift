import Foundation

/// Which notes the cloud copy holds: those in the person's cloud choice (all folders, or chosen ones) that an AI tool could read anyway (`MCPPolicy`), and the
/// instruction notes (which tools are given whatever else they may read). A note no tool could read is never copied. The server applies the same rule to what it
/// is sent (`inCloudScope` in `cloud/src/settings.ts`), so a client that got it wrong cannot store more than this.
nonisolated struct CloudScope: Sendable {
    let settings: MCPSettings
    private let policy: MCPPolicy
    private let chosen: [String]
    private let instructions: String?

    init(_ settings: MCPSettings) {
        self.settings = settings
        policy = MCPPolicy(settings)
        chosen = settings.cloudFolders.compactMap(MCPPolicy.validFolder)
        instructions = MCPPolicy.validFolder(settings.instructionsFolder)
    }

    func includes(_ id: String) -> Bool {
        guard MCPPolicy.isNotePath(id) else { return false }
        let folder = FolderPath.parent(of: id)
        guard settings.cloudAll || (!folder.isEmpty && chosen.contains { MCPPolicy.isWithin(folder, folder: $0) }) else { return false }
        return policy.canRead(noteID: id) || (instructions != nil && folder == instructions)
    }

    /// What turning the copy on would copy, for the person to see first: the notes in scope, their size, and how they divide among the top-level folders.
    struct Preview: Equatable, Sendable {
        var notes = 0
        var bytes = 0
        /// Top-level folders (the workspace's root as "") in name order, with their notes.
        var folders: [CloudFolderCount] = []
    }

    func preview(of index: WorkspaceIndex) -> Preview {
        var result = Preview()
        var counts: [String: Int] = [:]
        for note in index.notes where includes(note.id) {
            result.notes += 1
            result.bytes += note.byteCount
            counts[note.folder.split(separator: "/").first.map(String.init) ?? "", default: 0] += 1
        }
        result.folders = counts.sorted { naturalOrder($0.key, $1.key) }.map { CloudFolderCount(name: $0.key, notes: $0.value) }
        return result
    }
}

/// A folder of the workspace (its top as "") and how many notes of the copy are in it, as the person is shown it: what turning the copy on would copy (`CloudScope.Preview`), and
/// what a removal the cloud held back would take away (`CloudSyncEngine.Confirmation`).
nonisolated struct CloudFolderCount: Equatable, Sendable {
    let name: String
    let notes: Int

    /// "Areas (12)", or "Notes at the top (3)".
    var label: String { (name.isEmpty ? "Notes at the top" : name) + " (\(notes))" }

    /// The labels of the first `limit` folders, and how many others there are: "Areas (12), Meetings (4), and 2 other folders".
    static func list(_ folders: [CloudFolderCount], limit: Int = .max) -> String {
        let shown = folders.prefix(limit).map(\.label).joined(separator: ", ")
        let more = folders.count - min(limit, folders.count)
        return more > 0 ? shown + ", and " + Plural.count(more, "other folder") : shown
    }
}
