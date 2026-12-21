import Foundation

/// Paths of folders (and notes) inside the vault: relative, `/`-separated, the empty path being the vault itself. The one
/// place that says how they are put together and taken apart, and when one is inside another.
nonisolated enum FolderPath {
    /// `name` inside `parent`.
    static func join(_ parent: String, _ name: String) -> String { parent.isEmpty ? name : parent + "/" + name }

    /// The folder `path` is in (`""` for the top level).
    static func parent(of path: String) -> String { (path as NSString).deletingLastPathComponent }

    /// The last part of `path`.
    static func name(of path: String) -> String { (path as NSString).lastPathComponent }

    /// The title of the note with this id: its file's name without `.md`.
    static func noteTitle(of id: String) -> String { String(name(of: id).dropLast(3)) }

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
