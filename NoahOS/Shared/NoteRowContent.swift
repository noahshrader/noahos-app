import Foundation

/// What a note's row shows of the note itself, on the Mac and the phone alike (each adds what its own list shows beside it): the note, the picture of its thumbnail if it has one,
/// and the icon before the row for the planner's own notes (`NoteGroup.symbols`). Values, so that a row is drawn again when these change and not whenever the index does.
struct NoteRowContent: Equatable {
    let note: NoteRecord
    let thumbnail: URL?
    let symbol: String?
}

extension VaultCore {
    func rowContent(of note: NoteRecord, symbol: String? = nil) -> NoteRowContent {
        NoteRowContent(note: note, thumbnail: vaultURL.flatMap { root in index.thumbnailAttachment(for: note.id).map { root.appendingPathComponent($0) } }, symbol: symbol)
    }
}
