import SwiftUI

// The empty and failed states both apps show, said once: the same words, the same icon, Title Case for the title (and a description in sentence case).

struct NoNotesView: View {
    var body: some View { ContentUnavailableView("No Notes", systemImage: Notes.symbol) }
}

struct NoNoteSelectedView: View {
    var body: some View { ContentUnavailableView("No Note Selected", systemImage: Notes.symbol) }
}

/// A note that could not be opened: `reason` says why when it is known (a download that failed), otherwise it is that the file could not be read.
struct UnreadableNoteView: View {
    var reason: String?
    var systemImage = "exclamationmark.triangle"

    var body: some View {
        ContentUnavailableView("Can’t Read This Note", systemImage: systemImage,
                               description: Text(reason ?? "The file could not be read. If it is stored in iCloud it may not have downloaded yet."))
    }
}
