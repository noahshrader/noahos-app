import Foundation

/// What a note's row shows of the note itself, on the Mac and the phone alike (each adds what its own list shows beside it): the note, the picture of its thumbnail if it has one. Values, so that a row is drawn again when these change and not whenever the index does.
struct NoteRowContent: Equatable {
    let note: NoteRecord
    let thumbnail: URL?
}

extension WorkspaceCore {
    func rowContent(of note: NoteRecord) -> NoteRowContent {
        NoteRowContent(note: note, thumbnail: workspaceURL.flatMap { root in index.thumbnailAttachment(for: note.id).map { root.appendingPathComponent($0) } })
    }
}
