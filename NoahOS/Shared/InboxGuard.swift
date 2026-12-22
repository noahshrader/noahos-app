import Foundation

/// A store that tells the person something that is not an error of the vault (edits kept in a copy, a link that could not be rewritten): what is said while
/// they have not seen the last is added to it, as paragraphs.
@MainActor protocol Noticing: AnyObject {
    var notice: String? { get set }
}

extension Noticing {
    func addNotice(_ message: String) { notice = [notice, message].compactMap { $0 }.joined(separator: "\n\n") }
}

/// What keeps the inbox as it is (`InboxSettings`), for the Mac's store and the phone's alike: each asks before it makes or moves something into
/// the inbox's folder, and before it renames, moves or deletes that folder, and says why when it does not.
@MainActor protocol InboxGuarded: AnyObject {
    var state: VaultState { get }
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
