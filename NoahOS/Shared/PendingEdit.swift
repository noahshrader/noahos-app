import Foundation

/// Where the text changed since it was last styled: nothing, one place (the range the edit made, in the new text), or more than one.
enum PendingEdit: Equatable {
    case none, one(NSRange), several

    mutating func record(_ range: NSRange) { self = self == .none ? .one(range) : .several }
    var range: NSRange? { if case .one(let r) = self { r } else { nil } }
}
