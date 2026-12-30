import Foundation

/// A store that tells the person something that is not an error of the workspace (edits kept in a copy, a link that could not be rewritten): what is said while
/// they have not seen the last is added to it, as paragraphs.
@MainActor protocol Noticing: AnyObject {
    var notice: String? { get set }
}

extension Noticing {
    func addNotice(_ message: String) { notice = [notice, message].compactMap { $0 }.joined(separator: "\n\n") }
}
