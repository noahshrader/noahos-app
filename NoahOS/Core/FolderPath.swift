import Foundation

/// Paths of folders (and notes) inside the workspace: relative, `/`-separated, the empty path being the workspace itself. The one
/// place that says how they are put together and taken apart, and when one is inside another.
nonisolated enum FolderPath {
    /// `name` inside `parent`.
    static func join(_ parent: String, _ name: String) -> String { parent.isEmpty ? name : parent + "/" + name }

    /// The folder a person typed, as a path in the workspace. It cannot lead out of the workspace: empty, `.` and `..` parts are dropped (and with nothing left, it is the top of
    /// the workspace, `""`).
    static func cleaned(_ typed: String) -> String {
        typed.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "." && $0 != ".." }.joined(separator: "/")
    }

    /// The folder `path` is in (`""` for the top level).
    static func parent(of path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// The last part of `path`.
    static func name(of path: String) -> String { (path as NSString).lastPathComponent }

    /// `path` is `folder` itself or something inside it.
    static func isWithin(_ path: String, folder: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }

    /// The folders `path` is inside, the outermost first: `A` and `A/B` for `A/B/C`; none at the top level.
    static func ancestors(of path: String) -> [String] {
        let parent = parent(of: path)
        return parent.isEmpty ? [] : ancestors(of: parent) + [parent]
    }

    /// The folders from just inside `root` down to `path`, each the one below the last: what a stack of screens opened from `root` to `path` holds.
    /// Empty when `path` is `root` itself, or is not inside it.
    static func steps(from root: String, to path: String) -> [String] {
        guard path != root, isWithin(path, folder: root) else { return [] }
        return steps(from: root, to: parent(of: path)) + [path]
    }

    /// `path` after the folder `old` was moved to `new`: itself, or something inside it, moves with it.
    static func afterMoving(_ path: String, from old: String, to new: String) -> String {
        path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
    }

    /// `folder` could be moved into `parent`: not where it already is, and not into itself or one of its own subfolders.
    static func canMove(_ folder: String, into parent: String) -> Bool {
        parent != Self.parent(of: folder) && !isWithin(parent, folder: folder)
    }
}

/// The names of notes: a note is a file whose name ends in `.md`, and its id is its path in the workspace. The one place that says so (the `.md` is
/// added, taken off and looked for here and nowhere else), as `FolderPath` is for the folders.
nonisolated enum NotePath {
    static let suffix = ".md"

    /// Whether a file's name is a note's: it ends in `.md`, in whatever case.
    static func isNote(_ name: String) -> Bool { name.lowercased().hasSuffix(suffix) }

    /// The id of the note called `title` in `folder`.
    static func id(folder: String, title: String) -> String { FolderPath.join(folder, title + suffix) }

    /// A note's id, or a name or path as a link or a person writes it, without its `.md` (as it is if it has none).
    static func withoutSuffix(_ name: String) -> String { isNote(name) ? String(name.dropLast(suffix.count)) : name }

    /// The title of the note with this id: its file's name without `.md`.
    static func title(of id: String) -> String { withoutSuffix(FolderPath.name(of: id)) }

    /// The title of the note in this file.
    static func title(of file: URL) -> String { withoutSuffix(file.lastPathComponent) }
}
