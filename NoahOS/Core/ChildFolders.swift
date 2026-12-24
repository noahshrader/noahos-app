import Foundation

/// The child folders a note list shows under its notes, last (the immediate folders of the open folder, under a "Folders" heading that rolls up). They
/// are shown in every folder that has some, and the person can roll the heading up, or hide the folders altogether, in one folder without
/// doing it in the others: each is kept on the device, by folder (`CollapsedSections`: `notes` for the heading rolled up, `hiddenFolders` for
/// the folders hidden), with the Hide Folders / Show Folders choice in the menu of the list's header.
nonisolated enum ChildFolders {
    static let heading = "Folders"

    /// What the heading, and the folders hidden, are remembered by in `CollapsedSections`: the open folder, so that what is done in one folder leaves
    /// the others' as they are.
    static func key(in place: SidebarItem?) -> String { CollapsedSections.key(place: place, heading: heading) }

    /// The title of the menu choice that hides the folders, or shows them again.
    static func toggleTitle(hidden: Bool) -> String { hidden ? "Show Folders" : "Hide Folders" }
    static func toggleSymbol(hidden: Bool) -> String { hidden ? "folder" : "folder.badge.minus" }
}

nonisolated extension Array where Element == FolderNode {
    /// The folders directly in the folder `place` is, in the order they are in here; none for any other place (All Notes, a tag).
    func children(of place: SidebarItem?) -> [FolderNode] {
        guard case .folder(let path)? = place else { return [] }
        return folders(in: path)
    }
}

nonisolated extension Array where Element == NoteGroup {
    /// The list as it is under another section (the folders', the day's note): a list with no sections (sorted by title) gets a "Notes" one, so that
    /// they and the notes are told apart. A list that has sections already is as it is.
    func underSections() -> [NoteGroup] {
        map { $0.title.isEmpty ? NoteGroup(title: NoteListing.notesTitle, notes: $0.notes) : $0 }
    }
}
