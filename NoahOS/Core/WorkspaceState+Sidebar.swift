import Foundation

nonisolated extension WorkspaceState {
    /// Opens the folders above `path` in the sidebar, so that its row is shown: a folder reached from elsewhere (the notes list's, a link, a search) is
    /// seen in the tree, however far down it is. Folders that are open stay so, and the folder itself is not opened.
    mutating func expandAncestors(of path: String) {
        for ancestor in FolderPath.ancestors(of: path) { setExpanded(ancestor, true) }
    }
}
