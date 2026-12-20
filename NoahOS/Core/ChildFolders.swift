import Foundation

/// The child folders a note list can show above its notes (the immediate folders of the open folder, under a "Folders" heading that rolls up).
/// Whether they are shown, and whether the heading is rolled up, are the person's on each device, one answer for every folder (`UserDefaults`, so
/// `@AppStorage` reads them on both platforms; the phone's is a switch in the Settings app's page for NoahOS, `Settings.bundle`, whose key is `showKey`).
nonisolated enum ChildFolders {
    /// Whether a folder's list has its folders above its notes. Off until turned on.
    static let showKey = "showsChildFolders"
    /// Whether the "Folders" heading is rolled up. Open until it is rolled up, in every folder at once.
    static let collapsedKey = "childFoldersCollapsed"
}

nonisolated extension Array where Element == FolderNode {
    /// The folders directly in the folder `place` is, in the order they are in here; none for any other place (All Notes, a tag).
    func children(of place: SidebarItem?) -> [FolderNode] {
        guard case .folder(let path)? = place else { return [] }
        return folders(in: path)
    }
}
