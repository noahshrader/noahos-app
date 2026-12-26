import SwiftUI

/// What a person is asked to delete, which says what becomes of it.
enum DeletionKind {
    case note, folder, picture

    /// A picture is taken out of a note; its file is not touched.
    private static let pictureConsequence = "It is taken out of the note. The picture’s file stays in the vault."

    /// What the question says will happen: on the Mac the Trash, on the phone the vault's own deletion (the system's Recently Deleted for a file
    /// in iCloud Drive).
    fileprivate var consequence: String {
        #if os(macOS)
        switch self {
        case .note: "It goes to the Trash, and can be put back from there."
        case .folder: "The folder and everything in it goes to the Trash, and can be put back from there."
        case .picture: Self.pictureConsequence
        }
        #else
        switch self {
        case .note: "It is deleted from the vault, on every device."
        case .folder: "The folder and everything in it is deleted from the vault, on every device."
        case .picture: Self.pictureConsequence
        }
        #endif
    }
}

extension View {
    /// The question that comes before a note, a folder or a picture in a note is deleted, the same wherever it is asked (a swipe, a menu): it is asked when `item`
    /// is set, and `delete` is called with it only if it is answered yes. `name` is what the item is called in the question. It is an alert, a modal
    /// in the middle of the screen with Delete and Cancel, and not a confirmation dialog, which the phone draws as a popover pointing at the row the swipe was on.
    func confirmingDeletion<Item>(of item: Binding<Item?>, kind: DeletionKind, named name: @escaping (Item) -> String,
                                  delete: @escaping (Item) -> Void) -> some View {
        alert(
            item.wrappedValue.map { "Delete “\(name($0))”?" } ?? "",
            isPresented: .isPresent(item),
            presenting: item.wrappedValue
        ) { item in
            Button("Delete", role: .destructive) { delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(kind.consequence)
        }
    }
}
