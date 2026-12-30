import Foundation

/// What an AI provider connected over MCP may see and write in a workspace, kept in the workspace's state file so it follows the folders it names
/// when they move. A new workspace starts with everything open (`readAll`, `writeAll`): the person narrows it to chosen folders. A file that
/// has MCP settings but no such choice is older, from when nothing was open by default, and stays narrowed.
///
/// Whether the server runs, its port and its credentials are this Mac's (`MCPDevice`), not the workspace's.
nonisolated struct MCPSettings: Codable, Equatable, Sendable {
    /// Every note in the workspace (not what is hidden) may be searched and read, whatever `readFolders` says.
    var readAll = true
    /// Every note may have a section added and notes may be made anywhere, whatever `writeFolders` says. Still only when told to, and
    /// nothing already written is changed or deleted.
    var writeAll = true
    /// With `readAll` off: folders whose notes a provider may search and read, and below them.
    var readFolders: [String] = []
    /// With `writeAll` off: folders where a provider may add to notes that are already there, and create notes, besides the inbox, but only when it is
    /// told to by the person (a tool says so; the inbox is where everything else goes).
    var writeFolders: [String] = []
    /// Where a note a provider makes is put unless it was asked to put it somewhere else. Always readable and writable.
    var inboxFolder = "AI/Inbox"
    /// The notes that tell providers how to behave: `General` for everyone, and a note for each workflow (the topics `get_instructions` offers).
    var instructionsFolder = "AI/Instructions"
    /// How ChatGPT-style clients sign in (the provider's address, the audience, who is allowed). Kept here, with the workspace, so that a new Mac
    /// that opens the workspace already has it. Nothing in it is secret: they are public identifiers.
    var provider = MCPOAuthSettings()
    /// The address the server is reached at from outside, as a provider is told it (a tunnel's).
    var publicURL = ""
    /// With a cloud copy of the notes turned on (a choice this Mac makes, `CloudModel`): every note an AI tool could read is copied, or only the notes in
    /// `cloudFolders` (with `cloudAll` off). What is copied is always also within what `readAll`/`readFolders` let a tool read.
    var cloudAll = true
    var cloudFolders: [String] = []

    init() {}

    /// Any key that is missing keeps its default, so a hand-edited or older file still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        readAll = try c.decodeIfPresent(Bool.self, forKey: .readAll) ?? false
        writeAll = try c.decodeIfPresent(Bool.self, forKey: .writeAll) ?? false
        readFolders = try c.decodeIfPresent([String].self, forKey: .readFolders) ?? readFolders
        writeFolders = try c.decodeIfPresent([String].self, forKey: .writeFolders) ?? writeFolders
        inboxFolder = try c.decodeIfPresent(String.self, forKey: .inboxFolder) ?? inboxFolder
        instructionsFolder = try c.decodeIfPresent(String.self, forKey: .instructionsFolder) ?? instructionsFolder
        provider = try c.decodeIfPresent(MCPOAuthSettings.self, forKey: .provider) ?? provider
        publicURL = try c.decodeIfPresent(String.self, forKey: .publicURL) ?? publicURL
        cloudAll = try c.decodeIfPresent(Bool.self, forKey: .cloudAll) ?? true
        cloudFolders = try c.decodeIfPresent([String].self, forKey: .cloudFolders) ?? cloudFolders
    }

    /// The settings after a folder moved or was renamed.
    mutating func movedFolder(from old: String, to new: String) {
        func follow(_ path: String) -> String { FolderPath.afterMoving(path, from: old, to: new) }
        readFolders = readFolders.map(follow)
        writeFolders = writeFolders.map(follow)
        cloudFolders = cloudFolders.map(follow)
        inboxFolder = follow(inboxFolder)
        instructionsFolder = follow(instructionsFolder)
    }
}

/// What a connection may do. A credential has one of these.
nonisolated enum MCPScope: String, Codable, Sendable, CaseIterable {
    /// Search and read what is permitted.
    case read
    /// Read, and contribute (create notes in the inbox, add to the notes the person allowed).
    case contribute
}

/// Who is calling: what a credential says, not what the caller says of itself.
nonisolated struct MCPPrincipal: Equatable, Sendable {
    /// The name the person gave the connection ("ChatGPT", "Claude Code").
    var label: String
    var scope: MCPScope
}
