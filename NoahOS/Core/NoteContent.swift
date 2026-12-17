import Foundation

/// Whether a note's bytes can be edited as text without the editor changing them on save.
nonisolated enum NoteContent: Equatable, Sendable {
    case editable(String)
    case readOnly(String, ReadOnlyReason)   // lossy text for display only

    enum ReadOnlyReason: Equatable, Sendable {
        case invalidUTF8, carriageReturns, nulBytes

        var message: String {
            switch self {
            case .invalidUTF8: "This file isn't valid UTF-8 text, so it is shown read-only to avoid damaging it."
            case .carriageReturns: "This file uses Windows or classic Mac line endings, so it is shown read-only to keep them unchanged."
            case .nulBytes: "This file contains binary data, so it is shown read-only."
            }
        }
    }

    static func decode(_ data: Data) -> NoteContent {
        // `String(data:encoding:)` silently drops a leading byte-order mark, which would delete it on save.
        // It is only used to *validate*; the text itself is decoded in a way that keeps every scalar.
        let text = String(decoding: data, as: UTF8.self)
        guard String(data: data, encoding: .utf8) != nil else { return .readOnly(text, .invalidUTF8) }
        if data.contains(0x00) { return .readOnly(text, .nulBytes) }
        if data.contains(0x0D) { return .readOnly(text, .carriageReturns) }
        return .editable(text)
    }
}
