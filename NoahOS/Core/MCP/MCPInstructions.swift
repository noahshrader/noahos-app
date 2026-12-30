import Foundation

/// How providers are told to behave: notes in the workspace's instructions folder. `General` is for every provider and every workflow; each
/// other note is a topic for one workflow (`Goals review`, `Meeting notes`), asked for by name. They are ordinary notes, so they are
/// edited in the app, sync with the workspace and belong to no provider. A new workflow is a new note.
nonisolated enum MCPInstructions {
    static let generalTitle = "General"

    /// What the provider is told when the workspace has no `General` note: the principles, and how to use the tools.
    static let defaultGeneral = """
    # How to work with NoahOS

    NoahOS holds the person's notes, goals, plans and learnings as plain Markdown. You are one of several AI tools that read from it and add to it. What you add stays after this conversation, and other tools will read it, so write for a later reader.

    ## Principles

    - **Understand before you contribute.** Read the instructions, then search and read what is already there on the subject. Look at `get_context` first.
    - **Prefer meaning to volume.** Add what a person would want to find later: a decision, a learning, an obstacle, progress, a next step. Do not log every exchange.
    - **Do not duplicate.** Search before you create. If something is already there, add to it or leave it. Give every contribution a stable `contribution_id` so that doing the same thing twice adds nothing twice (for a scheduled review, use the workflow and the period, for example `goals-review/2026-W51`).
    - **Connect what relates.** Name the notes a contribution relates to in `related`.
    - **Say where it came from.** Always give `source`, the tool you are (ChatGPT, Claude), and, where you can, what it came from (a conversation, a meeting) in the text.
    - **Keep the kinds apart.** Mark each contribution as an `observation` (what you saw), a `recommendation` (what you suggest), a `decision` (what the person decided), a `fact` (established, with its source), a `learning`, an `obstacle` or a `next_step`. Never present a suggestion as a fact.
    - **Respect what the person wrote.** Their notes are theirs. You add to a note only when the person asked you to, and you never change or remove what is there. Unless you were asked to put something in a particular note, `create_note` puts it in the inbox, and the person decides where it goes.

    ## Tools

    `get_context`, `search_notes`, `list_notes` and `read_note` read what you may see. `create_note` adds a note to the inbox. `append_to_note` adds a dated section to a note the person allowed you to add to. Both write tools tell you when what you sent was already there.
    """

    /// What `initialize` says to every client: the general instructions, as long as a client will take, and where the rest is.
    static func summary(general: String) -> String {
        let limit = 6000
        let text = general.count > limit ? String(general.prefix(limit)) + "\n\n…" : general
        return text + "\n\nCall `get_instructions` for the instructions for a particular workflow."
    }

    struct Topic: Equatable, Sendable {
        let title: String
        let id: String
    }

    /// The topics the workspace has: its instruction notes other than `General`, by title.
    static func topics(in index: WorkspaceIndex, folder: String) -> [Topic] {
        guard let folder = MCPPolicy.validFolder(folder) else { return [] }
        return index.notes
            .filter { $0.folder == folder && PathKey.normalize($0.title) != PathKey.normalize(generalTitle) }
            .sorted { naturalOrder($0.title, $1.title) }
            .map { Topic(title: $0.title, id: $0.id) }
    }

    /// The general instructions: the workspace's `General` note, else the default.
    static func general(in index: WorkspaceIndex, folder: String, root: URL) -> String {
        guard let folder = MCPPolicy.validFolder(folder),
              let note = index.notes.first(where: { $0.folder == folder && PathKey.normalize($0.title) == PathKey.normalize(generalTitle) }),
              let text = body(ofNote: note.id, root: root) else { return defaultGeneral }
        return text
    }

    /// The note for a workflow, matched by its title (case, spaces and hyphens do not matter).
    static func topic(_ name: String, in index: WorkspaceIndex, folder: String, root: URL) -> (title: String, text: String)? {
        func key(_ s: String) -> String { PathKey.normalize(s).replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ") }
        guard let match = topics(in: index, folder: folder).first(where: { key($0.title) == key(name) }),
              let text = body(ofNote: match.id, root: root) else { return nil }
        return (match.title, text)
    }

    /// A note's text without its properties, read from the file as it is now.
    private static func body(ofNote id: String, root: URL) -> String? {
        guard let (data, _) = NoteWriter.read(root.appendingPathComponent(id)), case .editable(let text) = NoteContent.decode(data) else { return nil }
        return MCPNoteText.withoutProperties(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated enum MCPNoteText {
    /// `text` without its frontmatter.
    static func withoutProperties(_ text: String) -> String {
        guard text.hasPrefix("---"), let block = MarkdownBlocks.scan(text).frontmatter else { return text }
        let ns = text as NSString
        return ns.substring(from: min(NSMaxRange(block), ns.length)).trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
    }
}
