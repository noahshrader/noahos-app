import Foundation

/// What keeps the inbox as it is (`InboxSettings`), for the Mac's store and the phone's alike: each asks before it makes or moves something into
/// the inbox's folder, and before it renames, moves or deletes that folder, and says why when it does not.
@MainActor protocol InboxGuarded: AnyObject {
    var state: WorkspaceState { get }
    var errorMessage: String? { get set }
}

extension InboxGuarded {
    /// Whether a note or folder may be made in `folder`, or moved into it.
    func permitsAdding(to folder: String) -> Bool {
        guard state.inbox.allowsAdding(to: folder) else { errorMessage = InboxSettings.keptMessage; return false }
        return true
    }

    /// Whether `folder` may be renamed, moved or deleted.
    func permitsChanging(_ folder: String) -> Bool {
        guard !state.inbox.protects(folder) else { errorMessage = InboxSettings.keptMessage; return false }
        return true
    }
}
