import SwiftUI

/// The words and symbols of the menu items and swipe actions that note and folder lists share, said once: the SwiftUI menus on both platforms read them, and so does the phone's UIKit
/// sidebar (`SidebarList`) and the menu of a picture in a note (`PictureMenu`), so that they cannot drift apart.
enum WorkspaceMenuAction {
    case newNote, newFolder, rename, sortFolders, nameAscending, nameDescending, moveTo, topLevel, moveHere, pin, unpin, delete, copy, saveToPhotos

    var title: String {
        switch self {
        case .newNote: "New Note"
        case .newFolder: "New Folder…"
        case .rename: "Rename…"
        case .sortFolders: "Sort Folders"
        case .nameAscending: "Name (A to Z)"
        case .nameDescending: "Name (Z to A)"
        case .moveTo: "Move To"
        case .topLevel: "Top Level"
        case .moveHere: "Move Here"
        case .pin: "Pin"
        case .unpin: "Unpin"
        case .delete: "Delete"
        case .copy: "Copy"
        case .saveToPhotos: "Save to Photos"
        }
    }

    /// The symbol it is shown with, if it has one.
    var symbol: String? {
        switch self {
        case .newNote: "square.and.pencil"
        case .newFolder: "folder.badge.plus"
        case .rename: "pencil"
        case .sortFolders: "arrow.up.arrow.down"
        case .moveTo: "folder"
        case .pin: "pin"
        case .unpin: "pin.slash"
        case .delete: "trash"
        case .copy: "doc.on.doc"
        case .saveToPhotos: "square.and.arrow.down"
        case .nameAscending, .nameDescending, .topLevel, .moveHere: nil
        }
    }

    var isDestructive: Bool { self == .delete }
}

/// A menu item's label: its symbol and its title (`title` where it is worded differently, as Rename is where the name is edited in place).
struct WorkspaceMenuActionLabel: View {
    let action: WorkspaceMenuAction
    var title: String?

    var body: some View {
        if let symbol = action.symbol { Label(title ?? action.title, systemImage: symbol) } else { Text(title ?? action.title) }
    }
}

extension Button where Label == WorkspaceMenuActionLabel {
    init(_ action: WorkspaceMenuAction, title: String? = nil, perform: @escaping () -> Void) {
        self.init(role: action.isDestructive ? .destructive : nil, action: perform) { WorkspaceMenuActionLabel(action: action, title: title) }
    }
}
